package com.huluca.escreenrecorder

import android.content.Context
import org.robolectric.RuntimeEnvironment
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** A recording whose copy into Movies failed is kept, never thrown away, and tried again later. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MediaRepoUnsavedTest {
    private val ctx: Context = RuntimeEnvironment.getApplication()

    private fun recording(): File {
        val dir = File(ctx.cacheDir, "rec").also { it.mkdirs() }
        return File(dir, "rec_1.mp4").also { it.writeBytes(ByteArray(4096) { i -> i.toByte() }) }
    }

    @Test
    fun `a failed save keeps the recording aside with its duration`() {
        val f = recording()
        assertTrue(MediaRepo.keepUnsaved(ctx, f, 12345))
        assertFalse(f.exists())
        val kept = MediaRepo.unsavedDir(ctx).listFiles()!!.single()
        assertEquals("12345_rec_1.mp4", kept.name)
        assertEquals(4096L, kept.length())
    }

    @Test
    fun `a retry that can save publishes the kept recording and clears it`() {
        MediaRepo.keepUnsaved(ctx, recording(), 500)
        assertEquals(1, MediaRepo.retryUnsaved(ctx))
        assertEquals(0, MediaRepo.unsavedDir(ctx).listFiles()!!.size)
        // Nothing left: a second retry has nothing to do.
        assertEquals(0, MediaRepo.retryUnsaved(ctx))
    }
}
