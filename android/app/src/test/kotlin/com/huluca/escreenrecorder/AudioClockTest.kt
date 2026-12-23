package com.huluca.escreenrecorder

import com.huluca.escreenrecorder.capture.AudioClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class AudioClockTest {
    private val rate = 48_000
    private val chunk = 1024
    private val chunkUs = chunk * 1_000_000.0 / rate

    /** Feeds an hour of chunks from a microphone running at [realRate]; returns the worst gap to the wall. */
    private fun worstDrift(realRate: Double): Long {
        val clock = AudioClock(rate, chunk)
        val realChunkUs = chunk * 1_000_000.0 / realRate
        var wall = 100_000.0 + realChunkUs
        var worst = 0L
        var first = -1L
        var firstStart = 0L
        var last = -1L
        repeat((3_600_000_000.0 / realChunkUs).toInt()) {
            val pts = clock.next(wall.toLong())
            if (pts != null) {
                assertTrue("stamps must go forward", pts > last)
                last = pts
                val start = (wall - realChunkUs).toLong()
                if (first < 0) { first = pts; firstStart = start }
                worst = maxOf(worst, abs((pts - first) - (start - firstStart)))
            }
            wall += realChunkUs
        }
        return worst
    }

    @Test fun exactRateNeverCorrects() {
        assertTrue(worstDrift(48_000.0) < 1_000)
    }

    @Test fun slowOrFastMicrophoneStaysInSync() {
        // 0.1 % off is 3.6 s over an hour when only samples are counted.
        assertTrue(worstDrift(47_952.0) <= 60_000 + chunkUs.toLong())
        assertTrue(worstDrift(48_048.0) <= 60_000 + chunkUs.toLong())
    }

    @Test fun pausedTimeIsNotCounted() {
        val clock = AudioClock(rate, chunk)
        val a = clock.next(50_000)!!
        val b = clock.next(50_000 + chunkUs.toLong())!!
        assertEquals(chunkUs, (b - a).toDouble(), 1.0)
        // Wall time keeps going without the pause (the session takes it out), so the next stamp follows on.
        val c = clock.next(50_000 + 2 * chunkUs.toLong())!!
        assertEquals(chunkUs, (c - b).toDouble(), 1.0)
    }
}
