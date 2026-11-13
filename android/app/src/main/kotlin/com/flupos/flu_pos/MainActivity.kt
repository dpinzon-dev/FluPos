package com.flupos.flu_pos

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.media.AudioManager
import android.media.ToneGenerator
import android.print.PrintManager
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var receiptView: WebView? = null
    private var tone: ToneGenerator? = null
    private val bluetoothPrinter by lazy { BluetoothReceiptPrinter(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flupos/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pairedPrinters" -> bluetoothPrinter.paired(result)
                    "printDirect" -> bluetoothPrinter.print(
                        call.argument<String>("address").orEmpty(),
                        call.argument<Int>("width") ?: 384,
                        call.argument<List<Map<String, Any>>>("lines").orEmpty(),
                        result
                    )
                    "open" -> {
                        try {
                            val uri = Uri.parse(call.argument<String>("url") ?: "")
                            require(uri.scheme == "https" || uri.scheme == "http")
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("open", "Navegador no disponible", null)
                        }
                    }
                    "beep" -> {
                        runCatching {
                            val player = tone ?: ToneGenerator(AudioManager.STREAM_MUSIC, 75)
                                .also { tone = it }
                            player.startTone(ToneGenerator.TONE_PROP_BEEP, 130)
                        }
                        result.success(null)
                    }
                    "print" -> {
                        val html = call.argument<String>("html").orEmpty()
                        val view = WebView(this)
                        receiptView = view
                        view.webViewClient = object : WebViewClient() {
                            override fun onPageFinished(view: WebView, url: String?) {
                                view.webViewClient = WebViewClient()
                                try {
                                    val manager = getSystemService(Context.PRINT_SERVICE) as PrintManager
                                    manager.print("Recibo FluPos", view.createPrintDocumentAdapter("Recibo FluPos"), null)
                                    result.success(null)
                                } catch (error: Exception) {
                                    result.error("print", "Impresión no disponible", null)
                                }
                            }
                        }
                        view.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bluetoothPrinter.permissionResult(requestCode)
    }

    override fun onDestroy() {
        bluetoothPrinter.close()
        receiptView?.destroy()
        tone?.release()
        super.onDestroy()
    }
}


