package com.flupos.flu_pos

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.Uri
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.print.PrintManager
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var receiptView: WebView? = null
    private val bluetoothPrinter by lazy { BluetoothReceiptPrinter(this) }
    private var scanSound: SoundPool? = null
    private var scanBeepSample = 0
    private var scanErrorSample = 0
    private val readyScanSamples = mutableSetOf<Int>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RegisterCheckJob.schedule(this)
        prepareScanSound()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flupos/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appInfo" -> result.success(appInfo())
                    "registerCheckTime" -> result.success(RegisterCheckJob.checkTime(this))
                    "setRegisterCheckTime" -> {
                        val minutes = call.argument<Int>("minutes")
                        if (minutes != null && RegisterCheckJob.setCheckTime(this, minutes)) {
                            result.success(null)
                        } else {
                            result.error("register_check_time", null, null)
                        }
                    }
                    "pairedPrinters" -> bluetoothPrinter.paired(result)
                    "printDirect" -> bluetoothPrinter.print(
                        call.argument<String>("address").orEmpty(),
                        call.argument<Int>("width") ?: 384,
                        call.argument<List<Map<String, Any>>>("lines").orEmpty(),
                        call.argument<ByteArray>("logo"),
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
                    "scanFeedback" -> {
                        val sample = if (call.argument<Boolean>("error") == true) {
                            scanErrorSample
                        } else {
                            scanBeepSample
                        }
                        vibrateForScan()
                        if (sample in readyScanSamples) scanSound?.play(sample, 1f, 1f, 0, 0, 1f)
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

    @Suppress("DEPRECATION")
    private fun vibrateForScan() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            getSystemService(VIBRATOR_SERVICE) as? Vibrator
        }
        if (vibrator?.hasVibrator() != true) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createOneShot(55, VibrationEffect.DEFAULT_AMPLITUDE))
        } else {
            vibrator.vibrate(55L)
        }
    }

    @Suppress("DEPRECATION")
    private fun appInfo(): Map<String, String> {
        val info = packageManager.getPackageInfo(packageName, 0)
        val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        return mapOf(
            "name" to applicationInfo.loadLabel(packageManager).toString(),
            "version" to (info.versionName ?: ""),
            "buildNumber" to buildNumber.toString()
        )
    }

    private fun prepareScanSound() {
        if (scanSound != null) return
        val pool = SoundPool.Builder()
            .setMaxStreams(1)
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build())
            .build()
        pool.setOnLoadCompleteListener { _, sample, status ->
            if (scanSound === pool && status == 0) readyScanSamples.add(sample)
        }
        scanSound = pool
        scanBeepSample = pool.load(this, R.raw.scan_beep, 1)
        scanErrorSample = pool.load(this, R.raw.scan_error, 1)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bluetoothPrinter.permissionResult(requestCode)
    }

    override fun onDestroy() {
        scanSound?.release()
        scanSound = null
        readyScanSamples.clear()
        bluetoothPrinter.close()
        receiptView?.destroy()
        super.onDestroy()
    }
}


