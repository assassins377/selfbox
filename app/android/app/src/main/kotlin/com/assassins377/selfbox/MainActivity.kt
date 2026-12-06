package com.assassins377.selfbox

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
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
    private var multicastLock: WifiManager.MulticastLock? = null
    private var pendingFgStatus: String? = null

    private val notifyPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            val status = pendingFgStatus
            pendingFgStatus = null
            if (granted && status != null) launchForeground(status)
        }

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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "selfbox/lan")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        multicast(true)
                        result.success(null)
                    }
                    "release" -> {
                        multicast(false)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "selfbox/bg")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        ensureForeground(call.argument<String>("status") ?: "idle")
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, SyncService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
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

    private fun ensureForeground(status: String) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            pendingFgStatus = status
            notifyPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
            return
        }
        launchForeground(status)
    }

    private fun launchForeground(status: String) {
        val intent = Intent(this, SyncService::class.java).apply {
            action = SyncService.ACTION_START
            putExtra(SyncService.EXTRA_STATUS, status)
        }
        try {
            ContextCompat.startForegroundService(this, intent)
        } catch (_: Exception) {
            // Android rejects a foreground start from the background. The
            // transfer itself is not cancelled.
        }
    }

    private fun multicast(hold: Boolean) {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val lock = multicastLock ?: wm.createMulticastLock("selfbox").also {
            it.setReferenceCounted(false)
            multicastLock = it
        }
        if (hold) {
            if (!lock.isHeld) lock.acquire()
        } else if (lock.isHeld) {
            lock.release()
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
