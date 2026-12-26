package com.huluca.escreenrecorder

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * A clean recording must never take a touch from the recorded app. An invisible corner did: the first
 * tab of a bottom bar only buzzed, and the next press was swallowed and marked in the wrong place.
 * The windows need a device, so this checks what startClean puts on screen.
 */
class CleanModeTouchesTest {
    private val src = File("src/main/kotlin/com/huluca/escreenrecorder/RecorderService.kt").readText()

    @Test fun onlyTheLayerAndTheWatcherAreShown() {
        val body = src.substringAfter("private fun startClean(").substringBefore("private fun arm()")
        val shown = Regex("""\b([A-Z]\w+)\(\s*this\b""").findAll(body).map { it.groupValues[1] }.toList()
        assertEquals(listOf("MarkerLayer", "TouchWatcher"), shown)
    }

    @Test fun onlyTheNotificationButtonArmsTheLayer() {
        val calls = Regex("""\barm\(\)""").findAll(src).count()
        assertEquals("the ACTION_MARK call and the function itself", 2, calls)
        assertTrue(src.contains("ACTION_MARK -> arm()"))
    }
}
