package com.huluca.escreenrecorder.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ExportLimitsTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun `overlays go in groups of at most 15, in the same order`() {
        for (n in listOf(0, 1, 15, 16, 100)) {
            val all = (0 until n).toList()
            val groups = Exporter.overlayGroups(all)
            assertTrue(groups.all { it.size in 1..15 })
            assertEquals(all, groups.flatten())
        }
        assertEquals(1, Exporter.overlayGroups((0 until 15).toList()).size)
        assertEquals(2, Exporter.overlayGroups((0 until 16).toList()).size)
    }

    @Test fun `freeze frames take a bounded share of the progress bar`() {
        assertEquals(0f, Exporter.stillShare(0), 0f)
        assertEquals(0.3f, Exporter.stillShare(500), 1e-6f)
    }

    @Test fun `a picture cut off half way is never taken for a finished one`() {
        val out = File(tmp.root, "still.png")
        try {
            StillFrames.write(out) { it.writeText("half"); throw IllegalStateException("killed") }
            fail("must rethrow")
        } catch (_: IllegalStateException) {
        }
        assertFalse(out.exists())
        assertEquals(0, tmp.root.listFiles()!!.size)
        StillFrames.write(out) { it.writeText("whole") }
        assertEquals("whole", out.readText())
        assertEquals(1, tmp.root.listFiles()!!.size)
    }
}
