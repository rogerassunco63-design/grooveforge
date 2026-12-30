package com.grooveforge.grooveforge

import android.content.Context
import android.os.Build
import android.os.PowerManager

/**
 * Says how long to rest between two spells of heavy work, for the phone not to
 * get hot in the hand.
 *
 * Android slows everything down once it is too hot, instruments included.
 * This rests before that: longer the closer it is, and not at all while cool.
 * With [isGentle] it always rests some.
 */
class HeatGuard(context: Context, private val isGentle: Boolean) {
    companion object {
        /** Never so long that it seems to have stopped. */
        private const val LONGEST_MS = 15_000L
    }

    private val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager

    /** How long to rest, in milliseconds, after working for [workedMs]. */
    fun restAfter(workedMs: Long): Long {
        val share = maxOf(shareForHeadroom(), shareForStatus()) + if (isGentle) 0.5f else 0f
        return minOf((workedMs * share).toLong(), LONGEST_MS)
    }

    /** Rest for each second of work, by how near the limit is: 1 is there. */
    private fun shareForHeadroom(): Float {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return 0f
        // Not a number where the device does not tell.
        val headroom = power.getThermalHeadroom(0)
        return when {
            headroom >= 0.95f -> 2f
            headroom >= 0.85f -> 1f
            headroom >= 0.75f -> 0.4f
            else -> 0f
        }
    }

    /** The same by what Android has already begun to do about it. */
    private fun shareForStatus(): Float {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0f
        return when (power.currentThermalStatus) {
            PowerManager.THERMAL_STATUS_NONE -> 0f
            PowerManager.THERMAL_STATUS_LIGHT -> 0.4f
            PowerManager.THERMAL_STATUS_MODERATE -> 2f
            else -> 4f
        }
    }
}
