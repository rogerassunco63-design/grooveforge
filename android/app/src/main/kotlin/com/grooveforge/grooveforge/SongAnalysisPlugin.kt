package com.grooveforge.grooveforge

import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Offers [SongAnalyser] to Dart, which asks for one song at a time. */
class SongAnalysisPlugin : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.grooveforge/song_analysis"
        private const val TAG = "GrooveForgeAnalysis"

        /** As in [StemPlugin]: out of the way, but not on the slowest cores. */
        private const val PRIORITY = 5
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "analyse") {
            result.notImplemented()
            return
        }
        val beatModel = call.argument<String>("beatModel")!!
        val chordModel = call.argument<String>("chordModel")!!
        val song = call.argument<String>("song")!!
        val bassTrack = call.argument<String>("bassTrack")
        Thread {
            Process.setThreadPriority(PRIORITY)
            // Errors too: running out of memory is one.
            val outcome = runCatching {
                SongAnalyser().analyse(beatModel, chordModel, song, bassTrack)
            }
            mainHandler.post {
                outcome.fold(
                    onSuccess = {
                        result.success(
                            mapOf(
                                "beats" to it.beats,
                                "downbeats" to it.downbeats,
                                "chords" to it.chords,
                                "bass" to it.bass,
                            )
                        )
                    },
                    onFailure = {
                        Log.e(TAG, "analysis failed", it)
                        result.error("FAILED", it.toString(), null)
                    },
                )
            }
        }.start()
    }
}
