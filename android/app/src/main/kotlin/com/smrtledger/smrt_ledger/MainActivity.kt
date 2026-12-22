package com.smrtledger.smrt_ledger

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.OpenableColumns
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Lets the app open, read and replace a ledger file where the user keeps it, through the Storage
 * Access Framework. Nothing is copied into the app.
 */
class MainActivity : FlutterActivity() {
    companion object {
        const val TASK = "com.smrtledger.task."
    }

    private val pickRequestCode = 9412
    private val contactRequestCode = 9413
    private var channel: MethodChannel? = null
    private var pendingPick: MethodChannel.Result? = null
    private var openedFile: Uri? = null

    private var launch: MethodChannel? = null
    private var task: String? = null

    private var phoneTools: MethodChannel? = null
    private var pendingContact: MethodChannel.Result? = null
    private var player: MediaPlayer? = null
    private val printers by lazy { ReceiptPrinters(this) }

    // A cloud provider may have to download the file first, so this may not run on the main thread.
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The list of open apps must not show a picture of the books.
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
        if (savedInstanceState == null) noteOpenedFile(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        noteOpenedFile(intent)
        if (openedFile != null) channel?.invokeMethod("fileOpened", null)
        if (task != null) launch?.invokeMethod("taskChosen", null)
    }

    /** A file was tapped in a file manager or shared from another app, or a shortcut was tapped. */
    private fun noteOpenedFile(intent: Intent?) {
        val action = intent?.action ?: return
        when {
            action == Intent.ACTION_VIEW -> openedFile = intent.data
            action == Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                val shared = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                // Only what another app offers, never a path into this app's own files.
                if (shared?.scheme == "content") openedFile = shared
            }
            action.startsWith(TASK) -> task = action.removePrefix(TASK)
        }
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
        launch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.smrtledger/launch").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "takeTask") {
                    result.success(task)
                    task = null
                } else {
                    result.notImplemented()
                }
            }
        }
        val tools = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.smrtledger/phone_tools")
        phoneTools = tools
        tools.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickContacts" -> pickContact(result)
                "readText" -> {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    reply(result) { readText(bytes) }
                }
                "aesSeal", "aesOpen" -> {
                    // With the processor's own AES. The app compares it with its own before using it.
                    val mode = if (call.method == "aesSeal") Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE
                    reply(result) {
                        Cipher.getInstance("AES/GCM/NoPadding").run {
                            init(
                                mode,
                                SecretKeySpec(call.argument<ByteArray>("key")!!, "AES"),
                                GCMParameterSpec(128, call.argument<ByteArray>("nonce")!!),
                            )
                            updateAAD(call.argument<ByteArray>("aad")!!)
                            doFinal(call.argument<ByteArray>("bytes")!!)
                        }
                    }
                }
                "findPrinters" -> printers.find(result)
                "printBytes" -> printers.print(
                    call.argument<String>("id")!!, call.argument<String>("link")!!, call.argument<ByteArray>("bytes")!!, result,
                )
                "deviceLock" -> result.success(DeviceKey.kind(this))
                "saveKey" -> DeviceKey.save(this, call.argument<String>("id")!!, call.argument<ByteArray>("key")!!, result)
                "readKey" -> DeviceKey.read(this, call.argument<String>("id")!!, call.argument<String>("reason")!!, result)
                "deleteKey" -> {
                    DeviceKey.delete(this, call.argument<String>("id")!!)
                    result.success(null)
                }
                "playAudio" -> play(call.argument<ByteArray>("bytes")!!, result)
                "stopAudio" -> {
                    stopAudio()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The system's contact list. It hands over only the number that is chosen, without a permission. */
    private fun pickContact(result: MethodChannel.Result) {
        if (pendingContact != null) {
            result.error("BUSY", "The contacts are already open.", null)
            return
        }
        pendingContact = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(
                Intent(Intent.ACTION_PICK, Phone.CONTENT_URI),
                contactRequestCode,
            )
        } catch (e: Exception) {
            pendingContact = null
            result.error("NO_PICKER", "This device has no contacts app.", null)
        }
    }

    private fun readContact(uri: Uri): List<Map<String, Any>> {
        val columns = arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER)
        contentResolver.query(uri, columns, null, null, null)?.use {
            if (it.moveToFirst()) {
                val number = it.getString(1) ?: ""
                return listOf(mapOf("name" to (it.getString(0) ?: number), "phones" to listOf(number)))
            }
        }
        return emptyList()
    }

    /** Reads the text on a photo. The reader is part of the app and needs no connection. */
    private fun readText(bytes: ByteArray): List<Map<String, Any>> {
        val photo = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            ?: throw IOException("The picture cannot be read.")
        val reader = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            val found = Tasks.await(reader.process(InputImage.fromBitmap(photo, 0)))
            return found.textBlocks.flatMap { it.lines }.mapNotNull { line ->
                val box = line.boundingBox ?: return@mapNotNull null
                mapOf(
                    "text" to line.text,
                    "left" to box.left.toDouble() / photo.width,
                    "right" to box.right.toDouble() / photo.width,
                    "top" to box.top.toDouble() / photo.height,
                    "bottom" to box.bottom.toDouble() / photo.height,
                )
            }
        } finally {
            reader.close()
        }
    }

    /** Plays a voice note from memory, so that no copy is written to the phone. */
    private fun play(bytes: ByteArray, result: MethodChannel.Result) {
        stopAudio()
        try {
            player = MediaPlayer().apply {
                setDataSource(object : MediaDataSource() {
                    override fun getSize() = bytes.size.toLong()
                    override fun close() {}
                    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                        if (position >= bytes.size) return -1
                        val count = minOf(size, bytes.size - position.toInt())
                        System.arraycopy(bytes, position.toInt(), buffer, offset, count)
                        return count
                    }
                })
                setOnCompletionListener {
                    stopAudio()
                    phoneTools?.invokeMethod("audioFinished", null)
                }
                prepare()
                start()
            }
            result.success(null)
        } catch (e: Exception) {
            stopAudio()
            result.error("AUDIO", "This voice note could not be played.", null)
        }
    }

    private fun stopAudio() {
        player?.release()
        player = null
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

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == ReceiptPrinters.REQUEST_CODE) printers.onPermissionAnswer()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == contactRequestCode) {
            val result = pendingContact ?: return
            pendingContact = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
            } else {
                reply(result) { readContact(uri) }
            }
            return
        }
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
            } catch (e: OutOfMemoryError) {
                main.post { result.error("MEMORY", "Not enough memory.", null) }
            }
        }
    }

    override fun onDestroy() {
        stopAudio()
        worker.shutdown()
        super.onDestroy()
    }
}
