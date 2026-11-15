package com.flupos.flu_pos

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.ByteArrayOutputStream

internal object ReceiptEncoder {
    fun encode(width: Int, lines: List<Map<String, Any>>, logo: ByteArray?): ByteArray {
        require(width in 160..832 && width % 8 == 0)
        return ByteArrayOutputStream().apply {
            write(byteArrayOf(0x1B, 0x40, 0x1D, 0x4C, 0, 0, 0x1D, 0x57, width.toByte(), (width shr 8).toByte()))
            val receipt = EscPosRaster(this, width)
            if (logo != null) renderLogo(receipt, width, logo)
            for (line in lines) renderLine(receipt, width, line)
            receipt.finish()
            write(byteArrayOf(0x1B, 0x64, 0x03))
        }.toByteArray()
    }

    private fun renderLine(receipt: EscPosRaster, width: Int, line: Map<String, Any>) {
        val inset = (width / 64).coerceAtLeast(4)
        if (line["rule"] == true) {
            renderRows(receipt, width, 13) { canvas ->
                val paint = android.graphics.Paint().apply { color = Color.BLACK }
                for (left in inset until width - inset step 10) {
                    canvas.drawRect(left.toFloat(), 6f, minOf(left + 6, width - inset).toFloat(), 7f, paint)
                }
            }
            return
        }
        val text = line["text"] as? String ?: return
        val right = line["right"] as? String
        val quantity = line["qty"] as? String
        val columns = width - inset * 2
        val base = (width / 20f).coerceIn(17f, 30f)
        val paint = TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            textSize = when (line["size"]) {
                "small" -> base * .84f
                "heading" -> base * 1.2f
                "total" -> base * 1.3f
                else -> base
            }
            if (line["bold"] == true) typeface = Typeface.DEFAULT_BOLD
        }
        val numberPaint = TextPaint(paint)
        if (line["amount_bold"] == true) numberPaint.typeface = Typeface.DEFAULT_BOLD
        val rightWidth = right?.let {
            val limit = columns * .54f
            val desired = numberPaint.measureText(it)
            if (desired > limit - 4) numberPaint.textSize *= (limit - 4) / desired
            (numberPaint.measureText(it).toInt() + 4).coerceAtMost(limit.toInt())
        } ?: 0
        val qtyWidth = (columns * .17f).toInt()
        val indent = if (quantity != null || line["indent"] == true) qtyWidth else 0
        val leftWidth = columns - indent - rightWidth - if (right == null) 0 else inset
        fun layout(value: String, space: Int, alignment: Layout.Alignment, style: TextPaint = paint) =
            StaticLayout.Builder.obtain(value, 0, value.length, style, space)
                .setAlignment(alignment).setIncludePad(false).build()
        val left = layout(text, leftWidth,
            if (line["center"] == true) Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL)
        val qty = quantity?.let { layout(it, qtyWidth - inset, Layout.Alignment.ALIGN_NORMAL) }
        val amount = right?.let { layout(it, rightWidth, Layout.Alignment.ALIGN_OPPOSITE, numberPaint) }
        val height = maxOf(left.height, amount?.height ?: 0, qty?.height ?: 0) + 4
        renderRows(receipt, width, height) { canvas ->
            canvas.translate(inset.toFloat(), 0f)
            qty?.draw(canvas)
            canvas.translate(indent.toFloat(), 0f)
            left.draw(canvas)
            if (amount != null) {
                canvas.translate((columns - rightWidth - indent).toFloat(), 0f)
                amount.draw(canvas)
            }
        }
    }

    private fun renderLogo(receipt: EscPosRaster, width: Int, encoded: ByteArray) {
        val bitmap = BitmapFactory.decodeByteArray(encoded, 0, encoded.size) ?: return
        try {
            val scale = minOf((width * .7f) / bitmap.width, (width * .36f) / bitmap.height, 1f)
            val imageWidth = (bitmap.width * scale).toInt().coerceAtLeast(1)
            val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
            val left = (width - imageWidth) / 2
            val target = Rect(left, 0, left + imageWidth, height)
            renderRows(receipt, width, height + 6) { canvas ->
                canvas.drawBitmap(bitmap, null, target, TextPaint(android.graphics.Paint.FILTER_BITMAP_FLAG))
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun renderRows(receipt: EscPosRaster, width: Int, height: Int, draw: (Canvas) -> Unit) {
        val pixels = IntArray(width)
        for (top in 0 until height step 128) {
            val rows = minOf(128, height - top)
            val bitmap = Bitmap.createBitmap(width, rows, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(bitmap)
                canvas.drawColor(Color.WHITE)
                canvas.translate(0f, -top.toFloat())
                draw(canvas)
                for (y in 0 until rows) {
                    bitmap.getPixels(pixels, 0, width, 0, y, width, 1)
                    receipt.appendRow(pixels)
                }
            } finally {
                bitmap.recycle()
            }
        }
    }

}
