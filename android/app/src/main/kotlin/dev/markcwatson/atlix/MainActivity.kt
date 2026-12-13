package dev.markcwatson.atlix

import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val backupIo = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Copies an opened .atlix backup (content:// URI from Files, Gmail or
        // Drive) into the app cache so Dart can read it. See BackupIntake.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.markcwatson.atlix/backup_files")
            .setMethodCallHandler { call, result ->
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
                    } catch (e: Exception) {
                        runOnUiThread { result.error("copy_failed", e.message, null) }
                    }
                }
            }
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
        val out = File(dir, "incoming-" + System.currentTimeMillis() + ".atlix")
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
                    throw IOException("Not an Atlix backup")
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
