import com.grooveforge.grooveforge.SongAnalyser
import java.io.DataOutputStream
import java.io.File
fun main(a: Array<String>) {
    for (name in a) {
        val t = System.nanoTime()
        val r = SongAnalyser().analyse("beat_this_small.onnx", "btc_large_voca.onnx", "songs/$name.mono.wav")
        println("$name ${r.beats.size} ${r.downbeats.size} ${r.chords.size} in %.1f s".format((System.nanoTime() - t) / 1e9))
        for ((k, v) in mapOf("beats" to r.beats, "downbeats" to r.downbeats, "chords" to r.chords))
            DataOutputStream(File("songs/$name.$k.bin").outputStream().buffered()).use { o -> v.forEach(o::writeFloat) }
    }
}
