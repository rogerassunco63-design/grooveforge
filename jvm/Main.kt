import com.grooveforge.grooveforge.StemSeparator
fun main(a: Array<String>) {
    val names = listOf("drums","bass","other","vocals","guitar","piano")
    val t = System.nanoTime()
    val ok = StemSeparator().separate(a[0], "mix.wav", names.map { "j_$it.wav" }.toTypedArray(), { d, n -> println("window $d of $n") }, { false })
    println("done $ok in %.1f s".format((System.nanoTime() - t) / 1e9))
    println("cancelled " + StemSeparator().separate(a[0], "mix.wav", names.map { "k_$it.wav" }.toTypedArray(), { _, _ -> }, { true }))
    println(runCatching { StemSeparator().separate(a[0], "nothing.wav", names.map { "k_$it.wav" }.toTypedArray(), { _, _ -> }, { false }) })
}
