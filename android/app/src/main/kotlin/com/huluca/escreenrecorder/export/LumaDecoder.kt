package com.huluca.escreenrecorder.export

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri

/**
 * Small grey pictures (brightness only) of every frame in a time window, decoded in ONE forward
 * pass. Asking MediaMetadataRetriever for frames one by one decodes again from the previous key frame
 * for each of them: finding the places of 4 touches took 90 s on a 54 s recording. Here the window
 * around a touch costs one seek and ~100 frames of hardware decoding.
 *
 * The brightness comes straight from the decoder's Y plane (video range 16..235 stretched to 0..255,
 * close to what [TouchScan] computes from a bitmap), box-averaged down to [scanSize] with the video's own
 * aspect ratio.
 */
class LumaDecoder(
    ctx: Context,
    uri: Uri,
) : AutoCloseable {
    companion object {
        /**
         * The size a [vw] x [vh] video is looked at: 108 x 240 for a phone held upright, 240 x 108 for one on
         * its side. The nearly square inner screen of a foldable (and a tablet) is about 1.8 times as wide in
         * real size, so it keeps more pixels: a finger's dot must stay as big as on a phone to be recognised.
         */
        internal fun scanSize(vw: Int, vh: Int): Pair<Int, Int> {
            val short = minOf(vw, vh).toDouble()
            val long = maxOf(vw, vh).toDouble()
            val k = if (long / short >= 1.65) minOf(TouchScan.W / short, TouchScan.H / long) else WIDE_W / short
            return maxOf(1, Math.round(vw * k).toInt()) to maxOf(1, Math.round(vh * k).toInt())
        }

        private const val WIDE_W = 216
    }

    class Frame(val ms: Long, val luma: IntArray, val w: Int, val h: Int)

    private val ex = MediaExtractor()
    private val codec: MediaCodec
    private val track: Int
    private val format: MediaFormat

    init {
        // A file that cannot be opened, has no picture or no decoder must not leave the extractor open
        // (audit 22/12 native #12).
        try {
            ex.setDataSource(ctx, uri, null)
            track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: throw IllegalStateException("no video track")
            ex.selectTrack(track)
            format = ex.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        } catch (e: Throwable) {
            ex.release()
            throw e
        }
        try {
            codec.configure(format, null, null, 0)
            codec.start()
        } catch (e: Exception) {
            codec.release()
            ex.release()
            throw e
        }
    }

    /**
     * Every frame shown between [fromMs] and [toMs] (both included), oldest first. Starts from the key
     * frame before [fromMs]; frames before [fromMs] are decoded but not kept.
     */
    fun window(fromMs: Long, toMs: Long): List<Frame> {
        val out = ArrayList<Frame>()
        each(fromMs, toMs, 0.0) { out.add(it) }
        return out
    }

    /** The same frames one by one; above [fromY] (a share of the height) they are left black, which is much faster. */
    fun each(fromMs: Long, toMs: Long, fromY: Double, use: (Frame) -> Unit) {
        codec.flush()
        ex.seekTo(fromMs.coerceAtLeast(0) * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var idle = 0
        while (true) {
            if (!inputDone) {
                val i = codec.dequeueInputBuffer(5_000)
                if (i >= 0) {
                    val buf = codec.getInputBuffer(i)!!
                    val n = ex.readSampleData(buf, 0)
                    if (n < 0 || ex.sampleTime > toMs * 1000 + 200_000) {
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
                val ms = info.presentationTimeUs / 1000
                val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0 && ms >= fromMs - 40 && ms <= toMs) {
                    codec.getOutputImage(o)?.use { img -> use(lumaOf(img, ms, fromY)) }
                }
                codec.releaseOutputBuffer(o, false)
                if (eos || ms > toMs) break
            } else if (o == MediaCodec.INFO_TRY_AGAIN_LATER) {
                // A decoder that stops answering must not hold the caller for ever.
                if (++idle > 300) break
            }
        }
    }

    // One line of the picture: copying whole lines is many times faster than asking the buffer for each pixel.
    private var line = ByteArray(0)

    private fun lumaOf(img: android.media.Image, ms: Long, fromY: Double): Frame {
        val plane = img.planes[0]
        val buf = plane.buffer
        val row = plane.rowStride
        val pix = plane.pixelStride
        val vw = img.cropRect.width()
        val vh = img.cropRect.height()
        val ox = img.cropRect.left
        val oy = img.cropRect.top
        val (w, h) = scanSize(vw, vh)
        val out = IntArray(w * h)
        val need = (ox + vw - 1) * pix + 1
        if (line.size < need) line = ByteArray(need)
        val sums = IntArray(w)
        val counts = IntArray(w)
        for (y in (h * fromY).toInt() until h) {
            val sy0 = oy + y * vh / h
            val sy1 = maxOf(sy0 + 1, oy + (y + 1) * vh / h)
            sums.fill(0)
            counts.fill(0)
            // A sparse 4x4 sample of the cell is plenty for "did this part change".
            val stepY = maxOf(1, (sy1 - sy0) / 4)
            var yy = sy0
            while (yy < sy1) {
                buf.position(yy * row)
                buf.get(line, 0, need)
                for (x in 0 until w) {
                    val sx0 = ox + x * vw / w
                    val sx1 = maxOf(sx0 + 1, ox + (x + 1) * vw / w)
                    val stepX = maxOf(1, (sx1 - sx0) / 4)
                    var xx = sx0
                    while (xx < sx1) {
                        sums[x] += line[xx * pix].toInt() and 0xFF
                        counts[x]++
                        xx += stepX
                    }
                }
                yy += stepY
            }
            for (x in 0 until w) out[y * w + x] = ((sums[x] / counts[x] - 16) * 255 / 219).coerceIn(0, 255)
        }
        return Frame(ms, out, w, h)
    }

    override fun close() {
        try { codec.stop() } catch (_: Exception) {}
        try { codec.release() } catch (_: Exception) {}
        try { ex.release() } catch (_: Exception) {}
    }
}
