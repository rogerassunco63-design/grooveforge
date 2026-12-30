package com.grooveforge.grooveforge

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/** Offers [StemSeparator] to Dart, one song at a time. */
class StemPlugin(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.grooveforge/stems"
        private const val TAG = "GrooveForgeStems"

        /**
         * Below the interface and far below the sound, but above 9: from 10 on
         * Android keeps a thread to its slowest cores. The network's own
         * threads take after the one that starts them.
         */
        private const val PRIORITY = 5

        /** Threads for the network, and with less heat: half the work at a time. */
        private const val THREADS = 4
        private const val GENTLE_THREADS = 2

        /** How often a rest looks whether the song is still wanted. */
        private const val NAP_MS = 100L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val isCancelled = AtomicBoolean(false)
    private var isBusy = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "separate" -> separate(call, result)
            "cancel" -> {
                isCancelled.set(true)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Answers true when done, false when cancelled. */
    private fun separate(call: MethodCall, result: MethodChannel.Result) {
        if (isBusy) {
            result.error("BUSY", "a song is already being split", null)
            return
        }
        val song = call.argument<String>("song")!!
        val outputs = call.argument<List<String>>("outputs")!!.toTypedArray()
        val isGentle = call.argument<Boolean>("isGentle")!!
        deleteOldModels()
        isBusy = true
        isCancelled.set(false)
        Thread {
            Process.setThreadPriority(PRIORITY)
            // Errors too: running out of memory is one.
            val outcome = runCatching {
                val guard = HeatGuard(context, isGentle)
                val threads = if (isGentle) GENTLE_THREADS else THREADS
                var lastEnd = SystemClock.elapsedRealtime()
                val onProgress = { done: Int, total: Int ->
                    report(done, total)
                    val worked = SystemClock.elapsedRealtime() - lastEnd
                    if (done in 1 until total) rest(guard.restAfter(worked))
                    lastEnd = SystemClock.elapsedRealtime()
                }
                StemSeparator(context.assets, threads, onProgress, isCancelled::get)
                    .separate(song, outputs)
            }
            mainHandler.post {
                isBusy = false
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = {
                        Log.e(TAG, "separation failed", it)
                        result.error("FAILED", it.toString(), null)
                    },
                )
            }
        }.start()
    }

    /** Waits for [milliseconds], or until the song is no longer wanted. */
    private fun rest(milliseconds: Long) {
        val end = SystemClock.elapsedRealtime() + milliseconds
        while (!isCancelled.get() && SystemClock.elapsedRealtime() < end) Thread.sleep(NAP_MS)
    }

    /** Frees what the first test versions downloaded: the network now comes with the app. */
    private fun deleteOldModels() {
        File(context.filesDir, "models")
            .listFiles { file -> file.name.startsWith("demucs_") }
            ?.forEach { it.delete() }
    }

    private fun report(done: Int, total: Int) {
        mainHandler.post { channel.invokeMethod("progress", listOf(done, total)) }
    }
}
