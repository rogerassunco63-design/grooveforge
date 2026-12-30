package com.grooveforge.grooveforge

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

/**
 * Splits a song into its instruments with HTDemucs, on the device.
 *
 * The network runs in ONNX Runtime; everything about sound around it is in
 * native_audio/gf_stems.c. Nothing here belongs to Android, so that the whole
 * can be tried on a computer.
 */
class StemSeparator {
    companion object {
        /** Threads of the network: more than the fast cores only heats. */
        private const val THREADS = 4

        /** Sources of the network, and values kept for each band. */
        private const val SOURCES = 6L
        private const val PARTS = 4L
        private const val BANDS = 2048L

        init {
            System.loadLibrary("audio_input")
        }
    }

    private external fun open(song: String, outputs: Array<String>, window: Int): Long
    private external fun block(handle: Long, index: Int): ByteBuffer
    private external fun windows(handle: Long): Int
    private external fun next(handle: Long): Boolean
    private external fun add(handle: Long): Boolean
    private external fun close(handle: Long)

    /**
     * Splits [song], a stereo WAV at 44.1 kHz, into the six files [outputs],
     * in the network's order, with the network at [model].
     *
     * Reports each window through [onProgress], as done and total. Returns
     * false when [isCancelled] turned true. Throws when something fails.
     */
    fun separate(
        model: String,
        song: String,
        outputs: Array<String>,
        onProgress: (Int, Int) -> Unit,
        isCancelled: () -> Boolean,
    ): Boolean {
        val environment = OrtEnvironment.getEnvironment()
        options().use { options ->
            environment.createSession(model, options).use { session ->
                val handle = open(song, outputs, windowOf(session))
                if (handle == 0L) throw IOException("cannot open the files")
                try {
                    return run(environment, session, handle, onProgress, isCancelled)
                } finally {
                    close(handle)
                }
            }
        }
    }

    /**
     * Without ONNX Runtime's memory arena, which keeps every block it ever
     * took: it doubles the peak, and gains nothing when most of the time goes
     * into the sums.
     */
    private fun options() = OrtSession.SessionOptions().apply {
        setIntraOpNumThreads(THREADS)
        setCPUArenaAllocator(false)
        setMemoryPatternOptimization(false)
    }

    /** Samples in a window, which each version of the network fixes. */
    private fun windowOf(session: OrtSession): Int {
        val info = session.inputInfo.getValue("mix").info as TensorInfo
        return info.shape[2].toInt()
    }

    private fun run(
        environment: OrtEnvironment,
        session: OrtSession,
        handle: Long,
        onProgress: (Int, Int) -> Unit,
        isCancelled: () -> Boolean,
    ): Boolean {
        val window = windowOf(session).toLong()
        val columns = (window + 1023) / 1024
        val tensors = listOf(
            longArrayOf(1, 2, window),
            longArrayOf(1, 2, BANDS, columns, 2),
            longArrayOf(1, SOURCES, PARTS, BANDS, columns),
            longArrayOf(1, SOURCES, 2, window),
        ).mapIndexed { index, shape ->
            OnnxTensor.createTensor(environment, floats(handle, index), shape)
        }
        try {
            val inputs = mapOf("mix" to tensors[0], "spec" to tensors[1])
            // Written straight where gf_stems reads them.
            val results = mapOf("freq" to tensors[2], "time" to tensors[3])
            val total = windows(handle)
            var done = 0
            while (next(handle)) {
                if (isCancelled()) return false
                session.run(inputs, results).close()
                if (!add(handle)) throw IOException("no space left")
                onProgress(++done, total)
            }
            return true
        } finally {
            tensors.forEach { it.close() }
        }
    }

    /** Block [index] of the song being split, as numbers. */
    private fun floats(handle: Long, index: Int): FloatBuffer =
        block(handle, index).order(ByteOrder.nativeOrder()).asFloatBuffer()
}
