package com.flupos.flu_pos

import java.io.OutputStream

/** Packs consecutive receipt rows into ESC/POS raster images, MSB first. */
internal class EscPosRaster(private val output: OutputStream, width: Int) {
    private val bytesPerRow = (width + 7) / 8
    // Bound the height of each raster command for long receipts.
    private val rowsPerImage = 256
    private val raster = ByteArray(bytesPerRow * rowsPerImage)
    private var rows = 0

    fun appendRow(pixels: IntArray) {
        val offset = rows * bytesPerRow
        raster.fill(0, offset, offset + bytesPerRow)
        for ((x, pixel) in pixels.withIndex()) {
            val red = (pixel shr 16) and 0xff
            val green = (pixel shr 8) and 0xff
            val blue = pixel and 0xff
            // Match the Windows Print Agent's grayscale cutoff of 128.
            if (red * 19595 + green * 38470 + blue * 7471 < 128 * 65536) {
                val index = offset + x / 8
                raster[index] = (raster[index].toInt() or (0x80 shr (x % 8))).toByte()
            }
        }
        rows++
        if (rows == rowsPerImage) finish()
    }

    fun finish() {
        if (rows == 0) return
        output.write(byteArrayOf(
            0x1D, 0x76, 0x30, 0,
            bytesPerRow.toByte(), (bytesPerRow shr 8).toByte(),
            rows.toByte(), (rows shr 8).toByte(),
        ))
        output.write(raster, 0, bytesPerRow * rows)
        rows = 0
    }
}
