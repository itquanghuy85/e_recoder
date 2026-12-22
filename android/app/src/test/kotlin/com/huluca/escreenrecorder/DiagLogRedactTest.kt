package com.huluca.escreenrecorder

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DiagLogRedactTest {
    @After
    fun reset() {
        DiagLog.release = false
    }

    @Test
    fun `a debug build keeps every line as it is`() {
        DiagLog.release = false
        assertEquals("t=1200 spot=0.30, 0.60", DiagLog.redact("locate", "t=1200 spot=0.30, 0.60"))
    }

    @Test
    fun `a release build keeps no touch times or places and shortens content URIs`() {
        DiagLog.release = true
        assertNull(DiagLog.redact("locate", "t=1200 spot=0.30, 0.60"))
        assertNull(DiagLog.redact("touch", "t=1200 n=3"))
        assertEquals(
            "stop ok=true saved=content://…/1000123 error=null",
            DiagLog.redact("svc", "stop ok=true saved=content://media/external/video/media/1000123 error=null"),
        )
        assertEquals("saved uri=content://…/42", DiagLog.redact("dart", "saved uri=content://media/external/video/media/42"))
    }
}
