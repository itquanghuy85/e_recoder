package com.huluca.escreenrecorder.export

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Audit 22/12 native #13: Cancel while the export was being saved still saved it and reported "done".
 * Now a cancelled export reports nothing and the copy that was saved meanwhile is removed again.
 */
class SaveOutcomeTest {
    private val saved = mapOf<String, Any?>("uri" to "content://media/external/video/media/7", "name" to "ESR_edit.mp4")

    @Test fun savedAndNotCancelledIsDone() {
        val removed = mutableListOf<String>()
        assertEquals(Exporter.SaveOutcome.DONE, Exporter.saveOutcome(saved, cancelled = false) { removed += it })
        assertEquals(emptyList<String>(), removed)
    }

    @Test fun notSavedIsFailed() {
        assertEquals(Exporter.SaveOutcome.FAILED, Exporter.saveOutcome(null, cancelled = false) {})
    }

    @Test fun cancelledWhileSavingRemovesTheCopyAndReportsNothing() {
        val removed = mutableListOf<String>()
        assertEquals(Exporter.SaveOutcome.CANCELLED, Exporter.saveOutcome(saved, cancelled = true) { removed += it })
        assertEquals(listOf("content://media/external/video/media/7"), removed)
    }

    @Test fun cancelledAndNothingSavedRemovesNothing() {
        val removed = mutableListOf<String>()
        assertEquals(Exporter.SaveOutcome.CANCELLED, Exporter.saveOutcome(null, cancelled = true) { removed += it })
        assertEquals(emptyList<String>(), removed)
    }
}
