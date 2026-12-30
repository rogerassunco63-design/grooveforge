package com.grooveforge.grooveforge

import android.content.res.AssetManager
import java.io.IOException

/**
 * Splits a song into its instruments with HTDemucs, on the device.
 *
 * All the work is in native_audio/stem_network; its network comes with the
 * app, made by tools/stem_model.
 */
class StemSeparator(
    private val assets: AssetManager,
    /** Told of each window of the song, as done and total. */
    private val onProgress: (Int, Int) -> Unit,
    private val isCancelled: () -> Boolean,
) {
    companion object {
        private const val MODEL = "stems.mnn"

        /** Threads of the network: more than the fast cores only heats. */
        private const val THREADS = 4

        /** The first values of gf_split_end. */
        private const val DONE = 0
        private const val CANCELLED = 1

        init {
            System.loadLibrary("stem_network")
        }
    }

    private external fun split(
        assets: AssetManager, model: String, song: String, outputs: Array<String>, threads: Int,
    ): Int

    /**
     * Splits [song], a stereo WAV at 44.1 kHz, into the six files [outputs],
     * in the network's order. Returns false when cancelled. Throws when
     * something fails.
     */
    fun separate(song: String, outputs: Array<String>): Boolean =
        when (split(assets, MODEL, song, outputs, THREADS)) {
            DONE -> true
            CANCELLED -> false
            else -> throw IOException("the song could not be split")
        }

    /** Called by [split] before each window; returns whether to go on. */
    @Suppress("unused")
    private fun onWindow(done: Int, total: Int): Boolean {
        onProgress(done, total)
        return !isCancelled()
    }
}
