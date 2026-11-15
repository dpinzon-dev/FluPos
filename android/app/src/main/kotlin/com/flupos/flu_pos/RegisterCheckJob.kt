package com.flupos.flu_pos

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.TimeUnit

class RegisterCheckJob : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val hour = Calendar.getInstance(TimeZone.getTimeZone("America/Bogota"))
            .get(Calendar.HOUR_OF_DAY)
        if (hour < 8) return false

        return try {
            val worker = FlutterEngine(applicationContext)
            engine = worker
            val entrypoint = DartExecutor.DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "checkRegisterInBackground"
            )
            MethodChannel(worker.dartExecutor.binaryMessenger, "flupos/background_register")
                .setMethodCallHandler { call, result ->
                    if (call.method == "finished") {
                        result.success(null)
                        handler.post { finish(params) }
                    } else {
                        result.notImplemented()
                    }
                }
            worker.dartExecutor.executeDartEntrypoint(entrypoint)
            handler.postDelayed({ finish(params) }, TimeUnit.MINUTES.toMillis(2))
            true
        } catch (_: Exception) {
            releaseWorker()
            false
        }
    }

    override fun onStopJob(params: JobParameters): Boolean {
        releaseWorker()
        return true
    }

    override fun onDestroy() {
        releaseWorker()
        super.onDestroy()
    }

    private fun finish(params: JobParameters) {
        if (engine == null) return
        releaseWorker()
        jobFinished(params, false)
    }

    private fun releaseWorker() {
        handler.removeCallbacksAndMessages(null)
        val worker = engine
        engine = null
        worker?.destroy()
    }

    companion object {
        private const val JOB_ID = 8040

        fun schedule(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java) ?: return
            if (scheduler.allPendingJobs.any { it.id == JOB_ID }) return
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, RegisterCheckJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(TimeUnit.HOURS.toMillis(1))
                .setPersisted(true)
                .build()
            scheduler.schedule(job)
        }
    }
}
