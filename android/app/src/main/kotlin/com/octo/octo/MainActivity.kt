package com.octo.octo

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// audio_service keeps one FlutterEngine for the activity and the media
// service, so playback survives the activity being closed.
class MainActivity : AudioServiceActivity() {
    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "pickText" opens the system file picker and answers {name, text}, or null when the
        // user backs out. Used to import playlist CSV files.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILES_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "pickText") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (pendingPick != null) {
                result.error("busy", "A file is already being picked", null)
                return@setMethodCallHandler
            }
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf("text/csv", "text/comma-separated-values", "text/plain", "application/csv", "application/vnd.ms-excel"),
                )
            }
            pendingPick = result
            try {
                startActivityForResult(intent, PICK_TEXT)
            } catch (e: Exception) {
                pendingPick = null
                result.error("unavailable", "No file picker on this device", null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_TEXT) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val text = readText(uri)
                val name = displayName(uri)
                runOnUiThread { result.success(mapOf("name" to name, "text" to text)) }
            } catch (e: Exception) {
                runOnUiThread { result.error("read", e.message ?: "Couldn't read that file", null) }
            }
        }.start()
    }

    private fun readText(uri: Uri): String {
        val stream = contentResolver.openInputStream(uri) ?: throw IllegalStateException("Couldn't open that file")
        stream.use { input ->
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                out.write(buffer, 0, n)
                if (out.size() > MAX_BYTES) throw IllegalStateException("That file is too large")
            }
            return String(out.toByteArray(), Charsets.UTF_8)
        }
    }

    private fun displayName(uri: Uri): String? =
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }

    companion object {
        private const val FILES_CHANNEL = "octo/files"
        private const val PICK_TEXT = 4107
        private const val MAX_BYTES = 8 * 1024 * 1024
    }
}
