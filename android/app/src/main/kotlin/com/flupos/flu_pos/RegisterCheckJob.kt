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
    private var activeJob: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        activeJob = params
        try {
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
        } catch (_: Exception) {
            handler.post { finish(params) }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (activeJob == null) return false
        releaseWorker()
        return true
    }

    override fun onDestroy() {
        releaseWorker()
        super.onDestroy()
    }

    private fun finish(params: JobParameters) {
        if (activeJob !== params) return
        releaseWorker()
        // Scheduling the same job ID replaces the completed request.
        if (!enqueue(this, delayAfterCheck(this))) jobFinished(params, true)
    }

    private fun releaseWorker() {
        handler.removeCallbacksAndMessages(null)
        activeJob = null
        val worker = engine
        engine = null
        worker?.destroy()
    }

    companion object {
        private const val JOB_ID = 8040
        private const val DEFAULT_MINUTES = 8 * 60
        private const val CHECK_TIME = "minutes_since_midnight"
        private val retryDelay = TimeUnit.HOURS.toMillis(1)

        private fun preferences(context: Context) =
            context.getSharedPreferences("register_check", Context.MODE_PRIVATE)

        fun checkTime(context: Context): Int =
            preferences(context).getInt(CHECK_TIME, DEFAULT_MINUTES)

        fun setCheckTime(context: Context, minutes: Int): Boolean {
            if (minutes !in 0 until 24 * 60) return false
            val previous = checkTime(context)
            preferences(context).edit().putInt(CHECK_TIME, minutes).apply()
            if (schedule(context, replace = true)) return true
            preferences(context).edit().putInt(CHECK_TIME, previous).apply()
            return false
        }

        fun schedule(context: Context, replace: Boolean = false): Boolean {
            val scheduler = context.getSystemService(JobScheduler::class.java) ?: return false
            // Replace the hourly periodic job from older releases.
            if (!replace && scheduler.allPendingJobs.any { it.id == JOB_ID && !it.isPeriodic }) {
                return true
            }
            val now = clock()
            val due = configuredTime(now, checkTime(context))
            return enqueue(context, (due.timeInMillis - now.timeInMillis).coerceAtLeast(0))
        }

        private fun clock() = Calendar.getInstance(TimeZone.getTimeZone("America/Bogota"))

        private fun configuredTime(now: Calendar, minutes: Int) = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, minutes / 60)
            set(Calendar.MINUTE, minutes % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        private fun delayAfterCheck(context: Context): Long {
            val now = clock()
            val time = now.timeInMillis
            val due = configuredTime(now, checkTime(context))
            if (time < due.timeInMillis) return due.timeInMillis - time
            val midnight = configuredTime(now, 0).apply { add(Calendar.DAY_OF_YEAR, 1) }
            if (time + retryDelay < midnight.timeInMillis) return retryDelay
            due.add(Calendar.DAY_OF_YEAR, 1)
            return due.timeInMillis - time
        }

        private fun enqueue(context: Context, delay: Long): Boolean {
            val scheduler = context.getSystemService(JobScheduler::class.java) ?: return false
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, RegisterCheckJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setMinimumLatency(delay)
                .setPersisted(true)
                .build()
            return scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS
        }
    }
}
