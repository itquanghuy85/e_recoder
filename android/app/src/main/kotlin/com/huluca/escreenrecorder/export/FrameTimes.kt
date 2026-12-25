package com.huluca.escreenrecorder.export

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri

/**
 * Where the pictures of a video really are. A screen that stands still is recorded at about 2 pictures a
 * second, so "from 10.0 s" can mean the picture at 10.4 s: an effect that took the first picture it was
 * given for 10.0 s ran 0.4 s late, a privacy cover too. Reads times only, nothing is decoded.
 */
class FrameTimes(private val ctx: Context, private val uri: String) {
    private var ex: MediaExtractor? = null
    private var failed = false

    private fun open(): MediaExtractor? {
        if (failed) return null
        ex?.let { return it }
        val e = MediaExtractor()
        return try {
            if (uri.startsWith("content:") || uri.startsWith("file:")) e.setDataSource(ctx, Uri.parse(uri), null)
            else e.setDataSource(uri)
            val track = (0 until e.trackCount).first {
                e.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            }
            e.selectTrack(track)
            ex = e
            e
        } catch (_: Exception) {
            failed = true
            e.release()
            null
        }
    }

    /** The picture on screen at [ms] and the first one at or after it (null = none, or not readable). */
    fun around(ms: Long): Around {
        val e = open() ?: return Around(null, null)
        return try {
            e.seekTo(ms * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            pick(ms, generateSequence { e.sampleTime.takeIf { it >= 0 }?.also { e.advance() } })
        } catch (_: Exception) {
            Around(null, null)
        }
    }

    fun release() {
        ex?.release()
        ex = null
    }

    data class Around(val beforeMs: Long?, val afterMs: Long?)

    companion object {
        /** Pictures can be stored out of order (B-frames): this many more are looked at after the first later one. */
        private const val REORDER = 8

        /** [timesUs] in stored order, from a key picture at or before [ms]. */
        internal fun pick(ms: Long, timesUs: Sequence<Long>): Around {
            var before: Long? = null
            var after: Long? = null
            var past = 0
            for (us in timesUs) {
                if (us <= ms * 1000 && (before == null || us > before)) before = us
                if (us >= ms * 1000) {
                    if (after == null || us < after) after = us
                    if (++past > REORDER) break
                }
            }
            return Around(before?.div(1000), after?.div(1000))
        }
    }
}
