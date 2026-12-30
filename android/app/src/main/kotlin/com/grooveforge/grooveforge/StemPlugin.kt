package com.grooveforge.grooveforge

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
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
        deleteOldModels()
        isBusy = true
        isCancelled.set(false)
        Thread {
            Process.setThreadPriority(PRIORITY)
            // Errors too: running out of memory is one.
            val outcome = runCatching {
                StemSeparator(context.assets, ::report, isCancelled::get).separate(song, outputs)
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
