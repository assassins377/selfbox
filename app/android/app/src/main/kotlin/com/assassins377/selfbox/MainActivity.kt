package com.assassins377.selfbox

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import kotlin.concurrent.thread

/// Flutter activity plus a streaming "Save as" that does not load the file
/// into the Dart heap. file_picker 13.4.1 holds the whole byte array on
/// Android before the document dialog.
class MainActivity : FlutterFragmentActivity() {
    private var pending: MethodChannel.Result? = null
    private var pendingSource: String? = null

    private val saveAsLauncher =
        registerForActivityResult(
            androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult(),
        ) { result ->
            val callback = pending
            val source = pendingSource
            pending = null
            pendingSource = null
            if (callback == null) return@registerForActivityResult
            val uri = result.data?.data
            if (result.resultCode != Activity.RESULT_OK || uri == null || source == null) {
                callback.success(null)
                return@registerForActivityResult
            }
            thread(name = "selfbox-save") {
                try {
                    copyToUri(source, uri)
                    runOnUiThread { callback.success(uri.toString()) }
                } catch (e: Exception) {
                    runOnUiThread { callback.error("save_failed", e.message, null) }
                }
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "selfbox/files")
            .setMethodCallHandler { call, result ->
                if (call.method != "saveAs") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (pending != null) {
                    result.error("busy", "save already in progress", null)
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val name = call.argument<String>("name") ?: "file"
                if (path.isNullOrEmpty() || !File(path).isFile) {
                    result.error("not_found", "source missing", null)
                    return@setMethodCallHandler
                }
                pending = result
                pendingSource = path
                val intent =
                    Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, name)
                    }
                saveAsLauncher.launch(intent)
            }
    }

    private fun copyToUri(path: String, uri: Uri) {
        val out = contentResolver.openOutputStream(uri)
            ?: throw IllegalStateException("no output stream")
        out.use { output ->
            FileInputStream(path).use { input ->
                val buf = ByteArray(1 shl 20)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    output.write(buf, 0, n)
                }
                output.flush()
            }
        }
    }
}
