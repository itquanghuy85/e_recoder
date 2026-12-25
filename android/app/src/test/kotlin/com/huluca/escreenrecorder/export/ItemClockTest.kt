package com.huluca.escreenrecorder.export

import org.junit.Assert.assertEquals
import org.junit.Test

class ItemClockTest {
    @Test fun measuresFromTheFirstFrameOfTheSegment() {
        // The second segment of a sequence starts at ~3 s of sequence time.
        val c = ItemClock(clipStartMs = 3000)
        assertEquals(3000L, c.sourceMs(3_013_333))
        assertEquals(3500L, c.sourceMs(3_513_333))
    }

    @Test fun aFirstPictureThatComesLateIsNotTakenForTheStart() {
        // Cut at 10.0 s on a still page, the next picture is at 10.4 s.
        val c = ItemClock(clipStartMs = 10_000, leadMs = 400)
        assertEquals(10_400L, c.sourceMs(3_400_000))
        assertEquals(10_900L, c.sourceMs(3_900_000))
        assertEquals(9_600L, ItemClock(10_000, -1, leadMs = 400).sourceMs(0))
        assertEquals(10_000L, ItemClock(10_000, fixed = true).sourceMs(700_000))
    }

    @Test fun findsThePicturesAroundAMoment() {
        val a = FrameTimes.pick(10_000, sequenceOf(9_000_000L, 9_500_000L, 10_400_000L, 10_900_000L))
        assertEquals(FrameTimes.Around(9_500, 10_400), a)
        // stored out of order
        val b = FrameTimes.pick(100, sequenceOf(0L, 133_000L, 66_000L, 99_000L, 166_000L))
        assertEquals(FrameTimes.Around(99, 133), b)
        assertEquals(FrameTimes.Around(500, 500), FrameTimes.pick(500, sequenceOf(0L, 500_000L, 1_000_000L)))
    }

    @Test fun firstSegmentStartsAtItsClipStart() {
        val c = ItemClock(clipStartMs = 0)
        assertEquals(0L, c.sourceMs(0))
        assertEquals(1000L, c.sourceMs(1_000_000))
    }
}
