package dev.markcwatson.atlix

import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.OpenableColumns
import dev.markcwatson.atlix.car.CarBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val backupIo = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        // app_links reads the launch intent in super.onCreate.
        asViewIntent(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        asViewIntent(intent)
        super.onNewIntent(intent)
    }

    /** Turns a SEND of an .atlix file into a VIEW, which app_links delivers. */
    private fun asViewIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND) return
        val stream: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        val uri = stream ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
            ?: return
        intent.action = Intent.ACTION_VIEW
        intent.setDataAndType(uri, intent.type)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Copies an opened .atlix backup (content:// URI from Files, Gmail or
        // Drive) into the app cache so Dart can read it. See BackupIntake.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.markcwatson.atlix/backup_files")
            .setMethodCallHandler { call, result ->
                if (call.method == "freeBytes") {
                    // Free space for the backup free-space check (no probe files).
                    try {
                        val path = call.argument<String>("path") ?: filesDir.absolutePath
                        var dir = File(path)
                        while (!dir.exists() && dir.parentFile != null) dir = dir.parentFile!!
                        result.success(StatFs(dir.absolutePath).availableBytes)
                    } catch (e: Exception) {
                        result.success(null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "copyToCache") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val uriString = call.argument<String>("uri")
                if (uriString == null) {
                    result.error("bad_args", "uri missing", null)
                    return@setMethodCallHandler
                }
                backupIo.execute {
                    try {
                        val path = copyBackup(Uri.parse(uriString))
                        runOnUiThread { result.success(path) }
                    } catch (e: NotAtlixException) {
                        runOnUiThread { result.error("not_atlix", e.message, null) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("copy_failed", e.message, null) }
                    }
                }
            }
        // Keeps the screen awake while driving directions are active.
        // See lib/services/screen_wake.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.markcwatson.atlix/screen_wake")
            .setMethodCallHandler { call, result ->
                if (call.method != "setEnabled") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val enabled = call.arguments as? Boolean ?: false
                runOnUiThread {
                    if (enabled) {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                result.success(null)
            }
        // Rear camera horizontal field of view for the Star Finder overlay.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.markcwatson.atlix/camera_fov")
            .setMethodCallHandler { call, result ->
                if (call.method != "backCameraFovDeg") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(backCameraFovDeg())
                } catch (e: Exception) {
                    result.success(null)
                }
            }
        // GPS satellite status for the map GPS panel (Android only).
        GnssStatusStreamHandler.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Android Auto data bridge (lib/services/car/car_bridge.dart).
        CarBridge.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    /// Horizontal FOV (degrees) of the back camera along the sensor long side,
    /// from the focal length and physical sensor size.
    private fun backCameraFovDeg(): Double? {
        val manager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return null
        // Prefer the logical multi-camera (what the camera plugin opens), then
        // any other back camera.
        val ids = manager.cameraIdList.sortedByDescending { id ->
            val caps = manager.getCameraCharacteristics(id)
                .get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
            if (caps.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_LOGICAL_MULTI_CAMERA)) 1 else 0
        }
        for (id in ids) {
            val c = manager.getCameraCharacteristics(id)
            if (c.get(CameraCharacteristics.LENS_FACING) != CameraCharacteristics.LENS_FACING_BACK) continue
            val focals = c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS) ?: continue
            val size = c.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE) ?: continue
            // Assumption: the first entry of LENS_INFO_AVAILABLE_FOCAL_LENGTHS
            // is the main (widest non-ultrawide) lens of this back camera. On
            // logical multi-cameras the list can also contain the ultra-wide or
            // telephoto focal lengths, and the order is not guaranteed by the
            // API, so this is an approximation of the 1x preview FOV.
            val f = focals.firstOrNull() ?: continue
            if (f <= 0f) continue
            val longSide = maxOf(size.width, size.height)
            return Math.toDegrees(2.0 * Math.atan((longSide / (2.0 * f))))
        }
        return null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CarBridge.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        backupIo.shutdown()
        super.onDestroy()
    }

    /** Copies [uri] into cache/incoming_backups after checking it starts with
     *  ATLIX\0 and fits (size cap and free space). Returns the copy's path. */
    private fun copyBackup(uri: Uri): String {
        val declared = declaredSize(uri)
        val dir = File(cacheDir, "incoming_backups").apply { mkdirs() }
        val free = dir.usableSpace - SPACE_MARGIN
        if (declared != null && (declared > MAX_BACKUP_BYTES || declared > free)) {
            throw IOException("Backup too large for this device")
        }
        // Gmail and Drive content URIs rarely carry the extension, so the
        // provider's display name is used for the copy. The magic bytes below
        // decide whether it is an Atlix file either way.
        val out = File(dir, incomingName(displayName(uri)))
        val input = contentResolver.openInputStream(uri)
            ?: throw IOException("Cannot open the file")
        try {
            input.use { src ->
                val head = ByteArray(MAGIC.size)
                var read = 0
                while (read < head.size) {
                    val n = src.read(head, read, head.size - read)
                    if (n < 0) break
                    read += n
                }
                if (read < head.size || !head.contentEquals(MAGIC)) {
                    throw NotAtlixException()
                }
                out.outputStream().use { dst ->
                    dst.write(head)
                    var total = head.size.toLong()
                    val buf = ByteArray(1 shl 16)
                    while (true) {
                        val n = src.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > MAX_BACKUP_BYTES || total > free) {
                            throw IOException("Backup too large for this device")
                        }
                        dst.write(buf, 0, n)
                    }
                }
            }
        } catch (e: Exception) {
            out.delete()
            throw e
        }
        return out.absolutePath
    }

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) c.getString(0) else null
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun incomingName(name: String?): String {
        val stamp = System.currentTimeMillis()
        val base = name?.takeIf { it.lowercase().endsWith(".atlix") }
            ?.dropLast(".atlix".length)
            ?.replace(Regex("[^A-Za-z0-9._-]"), "_")
            ?.take(60)
        return if (base.isNullOrEmpty()) "incoming-$stamp.atlix" else "incoming-$stamp-$base.atlix"
    }

    private fun declaredSize(uri: Uri): Long? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
        }
    } catch (e: Exception) {
        null
    }

    companion object {
        private val MAGIC = byteArrayOf(0x41, 0x54, 0x4C, 0x49, 0x58, 0x00)
        private const val MAX_BACKUP_BYTES = 2L * 1024 * 1024 * 1024
        private const val SPACE_MARGIN = 50L * 1024 * 1024
    }
}

/** The opened file doesn't start with the ATLIX\0 header. */
class NotAtlixException : IOException("Not an Atlix backup")
