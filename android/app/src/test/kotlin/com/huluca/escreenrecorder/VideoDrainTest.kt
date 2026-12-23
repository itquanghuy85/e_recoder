package com.huluca.escreenrecorder

import com.huluca.escreenrecorder.capture.videoDrainGivesUp
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Audit 22/12 native #11: after Stop the video loop left at the first empty 10 ms poll, before the encoder
 * had handed over its last frames and end-of-stream: the end of the video was lost. It now waits for the
 * end-of-stream, up to a limit so a stuck encoder cannot hold the save.
 */
class VideoDrainTest {
    @Test fun whileRecordingAnEmptyPollIsNoReasonToLeave() {
        assertFalse(videoDrainGivesUp(eosAskedAtMs = 0L, nowMs = 99_999L))
    }

    @Test fun rightAfterStopItKeepsWaitingForTheLastFrames() {
        assertFalse(videoDrainGivesUp(eosAskedAtMs = 10_000L, nowMs = 10_010L))
        assertFalse(videoDrainGivesUp(eosAskedAtMs = 10_000L, nowMs = 11_500L))
    }

    @Test fun aStuckEncoderIsLeftAfterTheLimit() {
        assertTrue(videoDrainGivesUp(eosAskedAtMs = 10_000L, nowMs = 12_001L))
    }
}
