package com.grooveforge.grooveforge

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Listens to a song for its beats and chords, with two small networks.
 *
 * "Beat This!" (CPJKU) says how likely a beat, and the first of a bar, is
 * fifty times a second; BTC (Park et al.) which of 170 chords sounds, eleven
 * times a second. What to make of that is left to Dart. Like [StemSeparator],
 * nothing here belongs to Android.
 */
class SongAnalyser {
    /** What the networks answered, before any decision. */
    class Answer(val beats: FloatArray, val downbeats: FloatArray, val chords: FloatArray)

    companion object {
        /** Columns the beat network takes at a time, and those at either end
         * where it knows too little of what is around. */
        private const val CHUNK = 1500
        private const val BORDER = 6
        private const val MEL_BANDS = 128

        private const val COLUMNS = 108
        private const val BINS = 144

        /** Average and spread of what the chord network was trained on. */
        private const val MEAN = -2.2279878897355596f
        private const val SPREAD = 1.7191329394436938f

        init {
            System.loadLibrary("audio_input")
        }
    }

    private external fun open(song: String): Long
    private external fun columns(handle: Long): Int
    private external fun blocks(handle: Long): Int
    private external fun mel(handle: Long, first: Int, count: Int, out: ByteBuffer)
    private external fun constantQ(handle: Long, block: Int, out: ByteBuffer)
    private external fun close(handle: Long)

    private val environment = OrtEnvironment.getEnvironment()

    /** Listens to [song], a mono WAV at 22.05 kHz. Throws when it cannot. */
    fun analyse(beatModel: String, chordModel: String, song: String): Answer {
        val handle = open(song)
        if (handle == 0L) throw IOException("cannot read the song")
        try {
            val (beats, downbeats) = findBeats(beatModel, handle)
            return Answer(beats, downbeats, findChords(chordModel, handle))
        } finally {
            close(handle)
        }
    }

    /** Runs [body] with the network at [model], on two threads: it is quick. */
    private fun <T> withNetwork(model: String, body: (OrtSession) -> T): T =
        OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(2)
            environment.createSession(model, options).use(body)
        }

    private fun findBeats(model: String, handle: Long): Pair<FloatArray, FloatArray> {
        val total = columns(handle)
        val beats = FloatArray(total)
        val downbeats = FloatArray(total)
        val input = buffer(CHUNK * MEL_BANDS)
        val shape = longArrayOf(1, CHUNK.toLong(), MEL_BANDS.toLong())
        val kept = CHUNK - 2 * BORDER
        withNetwork(model) { network ->
            for (start in 0 until total step kept) {
                mel(handle, start - BORDER, CHUNK, input)
                val count = minOf(kept, total - start)
                OnnxTensor.createTensor(environment, input.asFloatBuffer(), shape).use { spect ->
                    network.run(mapOf("spect" to spect)).use { result ->
                        copy(result, "beat", beats, start, count)
                        copy(result, "downbeat", downbeats, start, count)
                    }
                }
            }
        }
        return beats to downbeats
    }

    /** Copies what is certain of the answer [name] to [target]. */
    private fun copy(
        result: OrtSession.Result, name: String, target: FloatArray, start: Int, count: Int,
    ) {
        val answer = (result.get(name).get() as OnnxTensor).floatBuffer
        answer.position(BORDER)
        answer.get(target, start, count)
    }

    private fun findChords(model: String, handle: Long): FloatArray {
        val count = blocks(handle)
        val input = buffer(COLUMNS * BINS)
        val values = input.asFloatBuffer()
        val shape = longArrayOf(1, COLUMNS.toLong(), BINS.toLong())
        var answers = FloatArray(0)
        withNetwork(model) { network ->
            for (block in 0 until count) {
                constantQ(handle, block, input)
                for (i in 0 until COLUMNS * BINS) values.put(i, (values.get(i) - MEAN) / SPREAD)
                OnnxTensor.createTensor(environment, input.asFloatBuffer(), shape).use { feature ->
                    network.run(mapOf("feature" to feature)).use { result ->
                        val answer = (result.get(0) as OnnxTensor).floatBuffer
                        val size = answer.remaining()
                        if (answers.isEmpty()) answers = FloatArray(size * count)
                        answer.get(answers, block * size, size)
                    }
                }
            }
        }
        return answers
    }

    /** Native memory for [size] numbers. */
    private fun buffer(size: Int): ByteBuffer =
        ByteBuffer.allocateDirect(size * 4).order(ByteOrder.nativeOrder())
}
