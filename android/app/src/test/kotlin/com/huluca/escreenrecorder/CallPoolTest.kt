package com.huluca.escreenrecorder

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CallPoolTest {
    @Test fun longJobsDoNotShareThePoolWithTheLibrary() {
        for (n in listOf("scanTouches", "locateTouches", "waveform", "processVoice", "loudness", "analyzeIdle")) {
            assertTrue(n, CallPools.isLong(n))
        }
        for (n in listOf("thumbnail", "listMedia", "renderText", "renderCue", "renderMarker", "mediaInfo", "frameAt")) {
            assertFalse(n, CallPools.isLong(n))
        }
    }
}
