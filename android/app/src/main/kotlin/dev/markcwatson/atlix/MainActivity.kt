package dev.markcwatson.atlix

import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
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
                Thread {
                    try {
                        val dir = File(cacheDir, "incoming_backups").apply { mkdirs() }
                        val out = File(dir, "incoming-" + System.currentTimeMillis() + ".atlix")
                        val input = contentResolver.openInputStream(Uri.parse(uriString))
                            ?: throw IOException("Cannot open " + uriString)
                        input.use { src -> out.outputStream().use { dst -> src.copyTo(dst) } }
                        runOnUiThread { result.success(out.absolutePath) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("copy_failed", e.message, null) }
                    }
                }.start()
            }
    }
}
