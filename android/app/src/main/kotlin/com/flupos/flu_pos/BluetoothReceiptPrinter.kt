package com.flupos.flu_pos

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

@SuppressLint("MissingPermission")
class BluetoothReceiptPrinter(private val activity: Activity) {
    private val serialPort = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    private val worker = Executors.newSingleThreadExecutor()
    private val timeouts = Executors.newSingleThreadScheduledExecutor()
    private var pendingPermission: MethodChannel.Result? = null
    private val adapter get() = activity.getSystemService(BluetoothManager::class.java)?.adapter
    private val permitted get() = Build.VERSION.SDK_INT < 31 ||
        activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    fun paired(result: MethodChannel.Result) {
        if (!permitted) {
            if (pendingPermission != null) {
                result.error("bluetooth_permission", null, null)
                return
            }
            pendingPermission = result
            activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), PERMISSION)
            return
        }
        listDevices(result)
    }

    private fun listDevices(result: MethodChannel.Result) {
        try {
            val bluetooth = adapter
            if (bluetooth?.isEnabled != true) {
                result.error("bluetooth_off", null, null)
                return
            }
            result.success(bluetooth.bondedDevices
                .filter { it.type != android.bluetooth.BluetoothDevice.DEVICE_TYPE_LE }
                .map { mapOf("name" to (it.name ?: it.address), "address" to it.address) }
                .sortedBy { it["name"] })
        } catch (_: SecurityException) {
            result.error("bluetooth_permission", null, null)
        }
    }

    fun permissionResult(requestCode: Int) {
        if (requestCode != PERMISSION) return
        val result = pendingPermission ?: return
        pendingPermission = null
        if (permitted) listDevices(result) else result.error("bluetooth_permission", null, null)
    }

    fun print(address: String, width: Int, lines: List<Map<String, Any>>, logo: ByteArray?, result: MethodChannel.Result) {
        if (!permitted) {
            result.error("bluetooth_permission", null, null)
            return
        }
        worker.execute {
            try {
                require(width in 160..832 && width % 8 == 0)
                val bluetooth = adapter
                if (bluetooth?.isEnabled != true) {
                    activity.runOnUiThread { result.error("bluetooth_off", null, null) }
                    return@execute
                }
                val printer = bluetooth.bondedDevices.firstOrNull { it.address == address }
                    ?: error("Printer not paired")
                val job = ReceiptEncoder.encode(width, lines, logo)
                printer.createRfcommSocketToServiceRecord(serialPort).use { socket ->
                    val timeout = timeouts.schedule({ runCatching { socket.close() } }, 20, TimeUnit.SECONDS)
                    try {
                        socket.connect()
                        val output = socket.outputStream
                        for (offset in job.indices step 512) {
                            output.write(job, offset, minOf(512, job.size - offset))
                            if (offset + 512 < job.size) Thread.sleep(8)
                        }
                        output.flush()
                    } finally {
                        timeout.cancel(false)
                    }
                }
                activity.runOnUiThread { result.success(null) }
            } catch (_: Exception) {
                activity.runOnUiThread { result.error("bluetooth_print", null, null) }
            }
        }
    }

    fun close() {
        worker.shutdown()
        timeouts.shutdown()
    }

    private companion object { const val PERMISSION = 701 }
}
