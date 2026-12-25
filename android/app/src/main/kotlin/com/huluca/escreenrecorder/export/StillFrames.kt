package com.huluca.escreenrecorder.export

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.net.Uri
import java.io.File
import java.io.IOException

/** PNG files for freeze frames and blank (black) gaps; the exporter turns them into image clips. */
object StillFrames {
    /** The exact frame of [uri] at [atMs], scaled to [w] x [h]. */
    fun frame(ctx: Context, uri: String, atMs: Long, w: Int, h: Int, dir: File): File {
        dir.mkdirs()
        val out = File(dir, "still2_${uri.hashCode()}_${atMs}_${w}x$h.png")
        if (out.exists() && out.length() > 0) return out
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(ctx, Uri.parse(uri))
            val asked = mmr.getFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST)
            // Some phones answer with a picture from many seconds earlier: checked against our own decoding.
            val shown = FrameGrabber.grab(ctx, Uri.parse(uri), atMs)
            val wrong = asked != null && shown != null && FrameGrabber.differ(FrameGrabber.points(asked), FrameGrabber.points(shown))
            if (wrong) com.huluca.escreenrecorder.DiagLog.log("still", "wrong picture from the phone at $atMs, using our own")
            val src = (if (wrong) shown else asked ?: shown)
                ?: mmr.getFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: throw IllegalStateException("no frame at $atMs")
            if (asked !== src) asked?.recycle()
            if (shown !== src) shown?.recycle()
            val bmp = if (src.width == w && src.height == h) src else Bitmap.createScaledBitmap(src, w, h, true)
            write(out) { f -> f.outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) } }
            if (bmp !== src) src.recycle()
            bmp.recycle()
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
        return out
    }

    fun black(w: Int, h: Int, dir: File): File {
        dir.mkdirs()
        val out = File(dir, "black_${w}x$h.png")
        if (out.exists() && out.length() > 0) return out
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        bmp.eraseColor(Color.BLACK)
        write(out) { f -> f.outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) } }
        bmp.recycle()
        return out
    }

    /** Writes next to [out] and renames: an app killed half way must not leave a broken picture that
     * later exports would take for a finished one. */
    internal fun write(out: File, body: (File) -> Unit) {
        // A name of its own: a cancelled export may still be writing the same picture.
        val tmp = File(out.path + "." + System.nanoTime() + ".part")
        try {
            body(tmp)
            if (!tmp.renameTo(out)) throw IOException("cannot write ${out.name}")
        } finally {
            tmp.delete()
        }
    }
}
