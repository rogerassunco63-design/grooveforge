package com.grooveforge.grooveforge

import android.app.ActivityManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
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
            "totalMemory" -> result.success(totalMemory())
            else -> result.notImplemented()
        }
    }

    /** Memory of the device, in bytes. */
    private fun totalMemory(): Long {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return ActivityManager.MemoryInfo().also(manager::getMemoryInfo).totalMem
    }

    /** Answers true when done, false when cancelled. */
    private fun separate(call: MethodCall, result: MethodChannel.Result) {
        if (isBusy) {
            result.error("BUSY", "a song is already being split", null)
            return
        }
        val model = call.argument<String>("model")!!
        val song = call.argument<String>("song")!!
        val outputs = call.argument<List<String>>("outputs")!!.toTypedArray()
        isBusy = true
        isCancelled.set(false)
        Thread {
            Process.setThreadPriority(PRIORITY)
            // Errors too: running out of memory is one.
            val outcome = runCatching {
                StemSeparator().separate(model, song, outputs, ::report, isCancelled::get)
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

    private fun report(done: Int, total: Int) {
        mainHandler.post { channel.invokeMethod("progress", listOf(done, total)) }
    }
}
