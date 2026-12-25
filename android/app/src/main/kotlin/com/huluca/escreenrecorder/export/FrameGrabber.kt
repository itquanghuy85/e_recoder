package com.huluca.escreenrecorder.export

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.media.Image
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import kotlin.math.abs

/**
 * The picture a video really shows at a moment, decoded from the key frame before it. A screen recording
 * has no even frame rate (a still page gives two pictures a second), and on some phones
 * MediaMetadataRetriever then hands out a picture from many seconds earlier.
 */
internal object FrameGrabber {
    /** The frame of [uri] on screen at [atMs], or null when this phone's decoder cannot hand out its pictures. */
    fun grab(ctx: Context, uri: Uri, atMs: Long): Bitmap? {
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(ctx, uri, null)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: return null
            ex.selectTrack(track)
            val format = ex.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            ex.seekTo(atMs.coerceAtLeast(0) * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val turn = if (format.containsKey(MediaFormat.KEY_ROTATION)) format.getInteger(MediaFormat.KEY_ROTATION) else 0
            return shownAt(codec, ex, atMs * 1000 + 999)?.let { rotated(it, turn) }
        } catch (e: Exception) {
            com.huluca.escreenrecorder.DiagLog.log("still", "own decode failed at $atMs: ${e.javaClass.simpleName}")
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            ex.release()
        }
    }

    /** Decodes on until a frame later than [atUs] comes out; the one before it is on screen at [atUs]. */
    private fun shownAt(codec: MediaCodec, ex: MediaExtractor, atUs: Long): Bitmap? {
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var held = -1
        var idle = 0
        while (true) {
            if (!inputDone) {
                val i = codec.dequeueInputBuffer(5_000)
                if (i >= 0) {
                    val n = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                    if (n < 0) {
                        codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                        ex.advance()
                    }
                }
            }
            val o = codec.dequeueOutputBuffer(info, 10_000)
            if (o >= 0) {
                idle = 0
                val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                val wanted = info.size > 0 && (info.presentationTimeUs <= atUs || held < 0)
                if (wanted) {
                    if (held >= 0) codec.releaseOutputBuffer(held, false)
                    held = o
                } else {
                    codec.releaseOutputBuffer(o, false)
                }
                if (eos || info.presentationTimeUs > atUs) break
            } else if (o == MediaCodec.INFO_TRY_AGAIN_LATER && ++idle > 300) {
                return null
            }
        }
        if (held < 0) return null
        val out = codec.getOutputFormat(held)
        return codec.getOutputImage(held)?.use { if (it.format == ImageFormat.YUV_420_888) bitmapOf(it, out) else null }
    }

    private fun bitmapOf(img: Image, f: MediaFormat): Bitmap {
        val full = f.containsKey(MediaFormat.KEY_COLOR_RANGE) && f.getInteger(MediaFormat.KEY_COLOR_RANGE) == MediaFormat.COLOR_RANGE_FULL
        val old = when (if (f.containsKey(MediaFormat.KEY_COLOR_STANDARD)) f.getInteger(MediaFormat.KEY_COLOR_STANDARD) else 0) {
            MediaFormat.COLOR_STANDARD_BT601_PAL, MediaFormat.COLOR_STANDARD_BT601_NTSC -> true
            MediaFormat.COLOR_STANDARD_BT709 -> false
            else -> minOf(img.cropRect.width(), img.cropRect.height()) < 720
        }
        val c = img.cropRect
        val w = c.width()
        val h = c.height()
        val (yp, up, vp) = img.planes
        val yb = yp.buffer; val ub = up.buffer; val vb = vp.buffer
        val px = IntArray(w * h)
        for (y in 0 until h) {
            val yr = (c.top + y) * yp.rowStride
            val cr = (c.top + y) / 2
            for (x in 0 until w) {
                val cx = (c.left + x) / 2
                px[y * w + x] = rgb(
                    yb.get(yr + (c.left + x) * yp.pixelStride).toInt() and 255,
                    ub.get(cr * up.rowStride + cx * up.pixelStride).toInt() and 255,
                    vb.get(cr * vp.rowStride + cx * vp.pixelStride).toInt() and 255,
                    old, full,
                )
            }
        }
        return Bitmap.createBitmap(px, w, h, Bitmap.Config.ARGB_8888)
    }

    /** One pixel, in 1/1024 steps. [bt601]: the older colour recipe of small videos; else BT.709. */
    internal fun rgb(y: Int, u: Int, v: Int, bt601: Boolean, full: Boolean): Int {
        val l = if (full) y * 1024 else (y - 16) * 1192
        val d = u - 128
        val e = v - 128
        val k = if (full) 1024 else 1166
        val r = l + (if (bt601) 1436 else 1613) * k / 1024 * e
        val g = l - (if (bt601) 352 else 192) * k / 1024 * d - (if (bt601) 731 else 479) * k / 1024 * e
        val b = l + (if (bt601) 1815 else 1900) * k / 1024 * d
        fun c(q: Int) = ((q + 512) shr 10).coerceIn(0, 255)
        return (0xFF shl 24) or (c(r) shl 16) or (c(g) shl 8) or c(b)
    }

    private fun rotated(b: Bitmap, turn: Int): Bitmap {
        if (turn % 360 == 0) return b
        val out = Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postRotate(turn.toFloat()) }, true)
        if (out !== b) b.recycle()
        return out
    }

    /** Whether two pictures of one size (brightness of points spread over them) show different things. */
    internal fun differ(a: IntArray, b: IntArray): Boolean {
        if (a.size != b.size) return true
        return a.indices.count { abs(a[it] - b[it]) > 40 } > a.size / 10_000
    }

    /** Brightness of 240 x 480 points spread over [b]: close enough to see another minute on the clock. */
    internal fun points(b: Bitmap): IntArray = IntArray(240 * 480) {
        val p = b.getPixel((it % 240 * 2 + 1) * b.width / 480, (it / 240 * 2 + 1) * b.height / 960)
        (((p shr 16) and 255) * 299 + ((p shr 8) and 255) * 587 + (p and 255) * 114) / 1000
    }
}
