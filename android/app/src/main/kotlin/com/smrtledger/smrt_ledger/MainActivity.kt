package com.smrtledger.smrt_ledger

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Lets the app open, read and replace a ledger file where the user keeps it, through the Storage
 * Access Framework. Nothing is copied into the app.
 */
class MainActivity : FlutterActivity() {
    private val pickRequestCode = 9412
    private var channel: MethodChannel? = null
    private var pendingPick: MethodChannel.Result? = null
    private var openedFile: Uri? = null

    // A cloud provider may have to download the file first, so this may not run on the main thread.
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) noteOpenedFile(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        noteOpenedFile(intent)
        if (openedFile != null) channel?.invokeMethod("fileOpened", null)
    }

    /** A file was tapped in a file manager. */
    private fun noteOpenedFile(intent: Intent?) {
        if (intent?.action == Intent.ACTION_VIEW) openedFile = intent.data
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.smrtledger/portable_file")
        this.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickExternalFile" -> pick(result)
                "takeOpenedFile" -> {
                    val uri = openedFile
                    openedFile = null
                    if (uri == null) result.success(null) else reply(result) { describe(uri) }
                }
                "readFile" -> {
                    val uri = Uri.parse(call.argument<String>("handle")!!)
                    reply(result) { read(uri) }
                }
                "writeFile" -> {
                    val handle = call.argument<String>("handle")!!
                    val bytes = call.argument<ByteArray>("bytes")!!
                    reply(result) {
                        val out = contentResolver.openOutputStream(Uri.parse(handle), "wt")
                            ?: throw IOException("The file cannot be written.")
                        out.use { it.write(bytes) }
                        mapOf("handle" to handle)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "The file picker is already open.", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, pickRequestCode)
        } catch (e: Exception) {
            pendingPick = null
            result.error("NO_PICKER", "This device has no file picker.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickRequestCode) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
        } else {
            reply(result) { describe(uri) }
        }
    }

    private fun describe(uri: Uri): Map<String, Any> {
        // Only a permission that lasts counts: without it the file could not be saved, or even
        // opened, after a restart. The app then works on a copy and says so.
        val canWrite = keepPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        if (!canWrite) keepPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return mapOf(
            "handle" to uri.toString(),
            "stableId" to uri.toString(),
            "fileName" to fileName(uri),
            "canWrite" to canWrite,
            "bytes" to read(uri),
        )
    }

    private fun keepPermission(uri: Uri, flags: Int): Boolean = try {
        contentResolver.takePersistableUriPermission(uri, flags)
        true
    } catch (_: SecurityException) {
        false
    }

    private fun read(uri: Uri): ByteArray =
        contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IOException("The file cannot be read.")

    private fun fileName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0)?.let { name -> return name }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "vault.smrtledg"
    }

    private fun reply(result: MethodChannel.Result, body: () -> Any?) {
        worker.execute {
            try {
                val value = body()
                main.post { result.success(value) }
            } catch (e: FileNotFoundException) {
                main.post { result.error("MISSING", e.message, null) }
            } catch (e: SecurityException) {
                main.post { result.error("DENIED", e.message, null) }
            } catch (e: Exception) {
                main.post { result.error("FILE", e.message, null) }
            }
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
