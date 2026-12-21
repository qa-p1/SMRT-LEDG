package com.smrtledger.smrt_ledger

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.smrtledger/portable_file"
    private val pickRequestCode = 9412
    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickExternalFile" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "File picker already open.", null)
                            return@setMethodCallHandler
                        }
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        startActivityForResult(intent, pickRequestCode)
                    }
                    "readUri" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr == null) {
                            result.error("ARG", "Missing uri", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val bytes = contentResolver.openInputStream(Uri.parse(uriStr))?.use { it.readBytes() }
                            if (bytes == null) {
                                result.error("READ", "Unable to open input stream", null)
                            } else {
                                result.success(bytes)
                            }
                        } catch (e: Exception) {
                            result.error("READ", e.message, null)
                        }
                    }
                    "writeUri" -> {
                        val uriStr = call.argument<String>("uri")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (uriStr == null || bytes == null) {
                            result.error("ARG", "Missing uri or bytes", null)
                            return@setMethodCallHandler
                        }
                        try {
                            contentResolver.openOutputStream(Uri.parse(uriStr), "wt")?.use { out ->
                                out.write(bytes)
                                out.flush()
                            } ?: throw IllegalStateException("Provider rejected write stream")
                            val meta = queryUriMeta(Uri.parse(uriStr))
                            result.success(meta)
                        } catch (e: Exception) {
                            result.error("WRITE", e.message, null)
                        }
                    }
                    "statUri" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr == null) {
                            result.error("ARG", "Missing uri", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(queryUriMeta(Uri.parse(uriStr)))
                        } catch (e: Exception) {
                            result.error("STAT", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == pickRequestCode) {
            val res = pendingPickResult
            pendingPickResult = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res.success(null)
                return
            }
            val uri = data.data!!
            var canWrite = false
            try {
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                contentResolver.takePersistableUriPermission(uri, flags)
                canWrite = true
            } catch (_: Exception) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: Exception) {}
            }
            try {
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                val meta = queryUriMeta(uri)
                res.success(
                    mapOf(
                        "uri" to uri.toString(),
                        "fileName" to (meta["fileName"] ?: "vault.smrtledg"),
                        "sizeBytes" to (bytes?.size ?: (meta["sizeBytes"] as? Int ?: 0)),
                        "lastModifiedMs" to (meta["lastModifiedMs"] ?: System.currentTimeMillis()),
                        "canWrite" to canWrite,
                        "bytes" to bytes
                    )
                )
            } catch (e: Exception) {
                res.error("PICK_READ", e.message, null)
            }
        }
    }

    private fun queryUriMeta(uri: Uri): Map<String, Any> {
        var name = "vault.smrtledg"
        var size = 0L
        var modified = System.currentTimeMillis()
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0) name = cursor.getString(nameIdx) ?: name
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0) size = cursor.getLong(sizeIdx)
                val modIdx = cursor.getColumnIndex("last_modified")
                if (modIdx >= 0 && !cursor.isNull(modIdx)) modified = cursor.getLong(modIdx)
            }
        }
        return mapOf(
            "fileName" to name,
            "sizeBytes" to size.toInt(),
            "lastModifiedMs" to modified
        )
    }
}
