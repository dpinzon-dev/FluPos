package com.flupos.flu_pos

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.OutputStream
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
                val job = ByteArrayOutputStream().apply {
                    write(byteArrayOf(0x1B, 0x40, 0x1D, 0x4C, 0, 0, 0x1D, 0x57, width.toByte(), (width shr 8).toByte()))
                    if (logo != null) writeLogo(this, width, logo)
                    for (line in lines) writeLine(this, width, line)
                    write(byteArrayOf(0x0A, 0x0A, 0x0A))
                }.toByteArray()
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

    private fun writeLine(output: OutputStream, width: Int, line: Map<String, Any>) {
        val text = line["text"] as? String ?: return
        val right = line["right"] as? String
        val paint = TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            textSize = (width / 20f).coerceIn(17f, 30f)
            if (line["bold"] == true) typeface = Typeface.DEFAULT_BOLD
        }
        val rightWidth = right?.let { (paint.measureText(it).toInt() + 2).coerceAtMost(width / 2) } ?: 0
        val leftWidth = if (right == null) width else width - rightWidth - 10
        fun layout(value: String, columns: Int, alignment: Layout.Alignment) =
            StaticLayout.Builder.obtain(value, 0, value.length, paint, columns)
                .setAlignment(alignment).setIncludePad(false).build()
        val left = layout(text, leftWidth,
            if (line["center"] == true) Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL)
        val amount = right?.let { layout(it, rightWidth, Layout.Alignment.ALIGN_OPPOSITE) }
        val height = maxOf(left.height, amount?.height ?: 0) + 3
        writeRaster(output, width, height) { canvas ->
            left.draw(canvas)
            if (amount != null) {
                canvas.translate((width - rightWidth).toFloat(), 0f)
                amount.draw(canvas)
            }
        }
    }

    private fun writeLogo(output: OutputStream, width: Int, encoded: ByteArray) {
        val bitmap = BitmapFactory.decodeByteArray(encoded, 0, encoded.size) ?: return
        try {
            val scale = minOf((width * .65f) / bitmap.width, 96f / bitmap.height, 1f)
            val imageWidth = (bitmap.width * scale).toInt().coerceAtLeast(1)
            val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
            val left = (width - imageWidth) / 2
            val target = Rect(left, 0, left + imageWidth, height)
            writeRaster(output, width, height + 6, bandHeight = 24) { canvas ->
                canvas.drawBitmap(bitmap, null, target, TextPaint(android.graphics.Paint.FILTER_BITMAP_FLAG))
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun writeRaster(
        output: OutputStream, width: Int, height: Int, bandHeight: Int = 96, draw: (Canvas) -> Unit
    ) {
        val bytesPerRow = width / 8
        val pixels = IntArray(width)
        for (top in 0 until height step bandHeight) {
            val rows = minOf(bandHeight, height - top)
            val bitmap = Bitmap.createBitmap(width, rows, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(bitmap)
                canvas.drawColor(Color.WHITE)
                canvas.translate(0f, -top.toFloat())
                draw(canvas)
                val raster = ByteArray(bytesPerRow * rows)
                for (y in 0 until rows) {
                    bitmap.getPixels(pixels, 0, width, 0, y, width, 1)
                    for (x in 0 until width) {
                        val pixel = pixels[x]
                        val luminance = Color.red(pixel) * 299 + Color.green(pixel) * 587 + Color.blue(pixel) * 114
                        if (luminance < 155000) {
                            val index = y * bytesPerRow + x / 8
                            raster[index] = (raster[index].toInt() or (0x80 shr (x % 8))).toByte()
                        }
                    }
                }
                output.write(byteArrayOf(0x1D, 0x76, 0x30, 0, bytesPerRow.toByte(), 0, rows.toByte(), 0))
                output.write(raster)
            } finally {
                bitmap.recycle()
            }
        }
    }

    fun close() {
        worker.shutdown()
        timeouts.shutdown()
    }

    private companion object { const val PERMISSION = 701 }
}
