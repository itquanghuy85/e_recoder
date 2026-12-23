package com.huluca.escreenrecorder

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Audit experience #4: a recording stopped from the notification ended on the notification shade being
 * pulled down (the shade lies above the touch watcher, so that pull is never heard as a touch). The
 * automatic edit now cuts the last moments before the stop, but never the answer to the last touch heard.
 */
class NotificationStopTailTest {
    @Test fun cutsTheShadePullBeforeTheStop() {
        assertEquals(20_000L - SHADE_PULL_MS, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = 5_000L, backInAppMs = -1L))
    }

    @Test fun keepsASecondAfterTheLastTouch() {
        assertEquals(20_000L, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = 19_000L, backInAppMs = -1L))
        assertEquals(17_000L + KEEP_AFTER_TOUCH_MS, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = 17_000L, backInAppMs = -1L))
    }

    @Test fun neverPastTheStopOrTheWayBackIntoTheApp() {
        assertEquals(20_000L, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = 19_800L, backInAppMs = -1L))
        assertEquals(16_000L, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = 5_000L, backInAppMs = 16_000L))
    }

    @Test fun noTouchHeardStillCuts() {
        assertEquals(20_000L - SHADE_PULL_MS, notificationStopTailMs(stopMs = 20_000L, lastTouchMs = -1L, backInAppMs = -1L))
        assertEquals(0L, notificationStopTailMs(stopMs = 1_000L, lastTouchMs = -1L, backInAppMs = -1L))
    }
}
