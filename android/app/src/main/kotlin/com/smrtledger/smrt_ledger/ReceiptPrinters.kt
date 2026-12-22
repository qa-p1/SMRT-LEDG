package com.smrtledger.smrt_ledger

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.PendingIntent
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/** Receipt printers that are paired over Bluetooth or on the USB cable. They get the bytes as they are. */
class ReceiptPrinters(private val activity: Activity) {
    companion object {
        const val REQUEST_CODE = 9414
        private const val USB_ANSWER = "com.smrtledger.USB_PRINTER"
        private val SERIAL_PORT = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var afterPermission: (() -> Unit)? = null

    private val adapter get() = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private val usb get() = activity.getSystemService(Context.USB_SERVICE) as UsbManager

    private fun mayUseBluetooth() = Build.VERSION.SDK_INT < 31 ||
        activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun withBluetooth(then: () -> Unit) {
        if (mayUseBluetooth() || adapter == null) return then()
        afterPermission = then
        activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), REQUEST_CODE)
    }

    fun onPermissionAnswer() {
        val next = afterPermission
        afterPermission = null
        next?.invoke()
    }

    private fun usbPrinterOf(device: UsbDevice) = (0 until device.interfaceCount).map { device.getInterface(it) }
        .firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_PRINTER }

    private fun usbId(d: UsbDevice) = "${d.vendorId}:${d.productId}"

    @SuppressLint("MissingPermission")
    fun find(result: MethodChannel.Result) = withBluetooth {
        reply(result) {
            val paired = if (mayUseBluetooth()) adapter?.bondedDevices.orEmpty() else emptySet()
            // Many cheap printers do not say that they are printers, so the others follow.
            val sorted = paired.sortedByDescending { it.bluetoothClass?.majorDeviceClass == BluetoothClass.Device.Major.IMAGING }
            val cable = usb.deviceList.values.filter { usbPrinterOf(it) != null }
            cable.map { mapOf("id" to usbId(it), "name" to (it.productName ?: "USB printer"), "link" to "usb") } +
                sorted.map { mapOf("id" to it.address, "name" to (it.name ?: it.address), "link" to "bluetooth") }
        }
    }

    fun print(id: String, link: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (link == "usb") {
            val device = usb.deviceList.values.firstOrNull { usbId(it) == id && usbPrinterOf(it) != null }
                ?: return result.error("PRINTER", "The printer is not on the cable.", null)
            withUsb(device) { allowed ->
                if (allowed) reply(result) { sendUsb(device, bytes) } else result.error("PRINTER", "The phone may not use the printer.", null)
            }
        } else {
            withBluetooth {
                reply(result) { sendBluetooth(id, bytes) }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun sendBluetooth(address: String, bytes: ByteArray) {
        val bluetooth = adapter ?: throw IOException("This phone has no Bluetooth.")
        if (!mayUseBluetooth()) throw IOException("The app may not use Bluetooth. Allow it in the settings of the phone.")
        if (!bluetooth.isEnabled) throw IOException("Bluetooth is off. Turn it on and try again.")
        val socket = bluetooth.getRemoteDevice(address).createRfcommSocketToServiceRecord(SERIAL_PORT)
        socket.use {
            try {
                it.connect()
            } catch (e: IOException) {
                throw IOException("The printer does not answer. Is it on and near?")
            }
            val out = it.outputStream
            for (from in bytes.indices step 1024) out.write(bytes, from, minOf(1024, bytes.size - from))
            out.flush()
            // Closing at once cuts off what a slow printer has not taken yet.
            Thread.sleep(500L + bytes.size / 20)
        }
    }

    private fun withUsb(device: UsbDevice, then: (Boolean) -> Unit) {
        if (usb.hasPermission(device)) return then(true)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                activity.unregisterReceiver(this)
                then(usb.hasPermission(device))
            }
        }
        val filter = IntentFilter(USB_ANSWER)
        if (Build.VERSION.SDK_INT >= 33) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @SuppressLint("UnspecifiedRegisterReceiverFlag")
            activity.registerReceiver(receiver, filter)
        }
        val answer = PendingIntent.getBroadcast(
            activity, 0, Intent(USB_ANSWER).setPackage(activity.packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        usb.requestPermission(device, answer)
    }

    private fun sendUsb(device: UsbDevice, bytes: ByteArray) {
        val port = usbPrinterOf(device)!!
        val out = (0 until port.endpointCount).map { port.getEndpoint(it) }
            .firstOrNull { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT }
            ?: throw IOException("This printer cannot be used directly.")
        val connection = usb.openDevice(device) ?: throw IOException("The printer could not be opened.")
        try {
            if (!connection.claimInterface(port, true)) throw IOException("Another app is using the printer.")
            var from = 0
            while (from < bytes.size) {
                val sent = connection.bulkTransfer(out, bytes, from, minOf(4096, bytes.size - from), 8000)
                if (sent <= 0) throw IOException("The printer stopped. Does it have paper?")
                from += sent
            }
            connection.releaseInterface(port)
        } finally {
            connection.close()
        }
    }

    private fun reply(result: MethodChannel.Result, body: () -> Any?) {
        worker.execute {
            try {
                val value = body()
                main.post { result.success(if (value == Unit) null else value) }
            } catch (e: Exception) {
                main.post { result.error("PRINTER", e.message, null) }
            }
        }
    }
}
