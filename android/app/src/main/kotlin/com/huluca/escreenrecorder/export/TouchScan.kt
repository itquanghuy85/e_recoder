package com.huluca.escreenrecorder.export

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max

/**
 * Finds the moments the user touched the screen in a recording, after the fact.
 *
 * "dots": Android's "Show taps" option puts a round spot under every finger, so a touch is a small
 * round patch that appears (and moves, and goes away) while the rest of the picture stays put. It is
 * found by comparing neighbouring frames; the result has a place (x, y as fractions of the frame).
 * "changes": without that option only the moment is known: the screen was still, then changed.
 */
object TouchScan {
    const val W = 108
    const val H = 240
    const val STEP_MS = 125L
    private const val MAX_FRAMES = 1500
    private const val DIFF = 24
    private const val MIN_AREA = 6
    private const val MAX_SIDE = 26
    private const val MIN_FILL = 0.5
    private const val MAX_CHANGED = 0.05
    private const val STILL_FRAMES = 3
    private const val PAGE_CHANGE = 0.02
    private const val MERGE_MS = 1000L

    class Touch(val tMs: Long, var x: Double, var y: Double, var durMs: Long = 0, var dist: Double = 0.0) {
        val startX = x
        val startY = y
        fun toMap(): Map<String, Any?> = mapOf("tMs" to tMs, "x" to x, "y" to y, "durMs" to durMs, "dist" to dist)
    }

    /** The single small round patch that differs between two frames, as fractions of the frame; else null. */
    internal fun patch(a: IntArray, b: IntArray, w: Int = W, h: Int = H): DoubleArray? {
        if (a.size != b.size || a.size != w * h) return null
        val changed = BooleanArray(a.size)
        var n = 0
        for (i in a.indices) if (abs(a[i] - b[i]) > DIFF) { changed[i] = true; n++ }
        if (n < MIN_AREA || n.toDouble() / a.size > MAX_CHANGED) return null
        // Connected patches (4-neighbours); specks of 1-2 pixels are compression noise.
        val seen = BooleanArray(a.size)
        var best: DoubleArray? = null
        var found = 0
        val stack = IntArray(a.size)
        for (s in a.indices) {
            if (!changed[s] || seen[s]) continue
            var sp = 0
            stack[sp++] = s
            seen[s] = true
            var area = 0
            var x0 = w; var x1 = 0; var y0 = h; var y1 = 0
            var sx = 0L; var sy = 0L
            while (sp > 0) {
                val p = stack[--sp]
                val px = p % w
                val py = p / w
                area++
                sx += px; sy += py
                if (px < x0) x0 = px
                if (px > x1) x1 = px
                if (py < y0) y0 = py
                if (py > y1) y1 = py
                if (px > 0 && changed[p - 1] && !seen[p - 1]) { seen[p - 1] = true; stack[sp++] = p - 1 }
                if (px < w - 1 && changed[p + 1] && !seen[p + 1]) { seen[p + 1] = true; stack[sp++] = p + 1 }
                if (py > 0 && changed[p - w] && !seen[p - w]) { seen[p - w] = true; stack[sp++] = p - w }
                if (py < h - 1 && changed[p + w] && !seen[p + w]) { seen[p + w] = true; stack[sp++] = p + w }
            }
            if (area < 3) continue
            found++
            val bw = x1 - x0 + 1
            val bh = y1 - y0 + 1
            val round = bw <= MAX_SIDE && bh <= MAX_SIDE && area >= MIN_AREA &&
                area.toDouble() / (bw * bh) >= MIN_FILL && max(bw, bh).toDouble() / minOf(bw, bh) <= 1.7
            if (round) best = doubleArrayOf((sx.toDouble() / area + 0.5) / w, (sy.toDouble() / area + 0.5) / h)
        }
        return if (found == 1) best else null
    }

    /** Chains patches into touches: patches that follow each other nearby belong to the same finger. */
    internal fun chain(patches: List<Triple<Long, Double, Double>>): List<Touch> {
        val out = ArrayList<Touch>()
        var cur: Touch? = null
        var lastT = 0L
        for ((t, x, y) in patches) {
            val c = cur
            if (c != null && t - lastT <= STEP_MS * 4 && hypot(x - c.x, y - c.y) < 0.25) {
                c.x = x; c.y = y
                c.durMs = t - c.tMs
                c.dist = max(c.dist, hypot(x - c.startX, y - c.startY))
            } else {
                cur = Touch(t, x, y).also { out.add(it) }
            }
            lastT = t
        }
        return out
    }

    /** Moments (ms) where a still picture suddenly changes a lot: a press is the likely cause. */
    internal fun changes(fraction: List<Double>, stepMs: Long = STEP_MS): List<Long> {
        val out = ArrayList<Long>()
        var still = 0
        for (i in fraction.indices) {
            val f = fraction[i]
            if (f >= PAGE_CHANGE) {
                val t = i * stepMs
                if (still >= STILL_FRAMES && (out.isEmpty() || t - out.last() >= MERGE_MS)) out.add(t)
                still = 0
            } else if (f < 0.002) still++ else still = 0
        }
        return out
    }

    fun scan(ctx: Context, uri: Uri, durationMs: Long, mode: String): List<Map<String, Any?>> {
        val mmr = MediaMetadataRetriever()
        val patches = ArrayList<Triple<Long, Double, Double>>()
        val fractions = ArrayList<Double>()
        try {
            mmr.setDataSource(ctx, uri)
            val step = max(STEP_MS, durationMs / MAX_FRAMES)
            var prev: IntArray? = null
            var t = 0L
            while (t <= durationMs) {
                val bmp = mmr.getScaledFrameAtTime(t * 1000, MediaMetadataRetriever.OPTION_CLOSEST, W, H)
                if (bmp == null) { fractions.add(0.0); t += step; continue }
                val luma = lumaOf(bmp)
                bmp.recycle()
                val p = prev
                if (p != null && p.size == luma.size) {
                    if (mode == "dots") patch(p, luma)?.let { patches.add(Triple(t, it[0], it[1])) }
                    var n = 0
                    for (i in p.indices) if (abs(p[i] - luma[i]) > DIFF) n++
                    fractions.add(n.toDouble() / p.size)
                } else fractions.add(0.0)
                prev = luma
                t += step
            }
        } catch (_: Exception) {
            // An unreadable file simply has no touches.
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
        if (mode == "dots") return chain(patches).map { it.toMap() }
        return changes(fractions).map { mapOf("tMs" to it, "x" to -1.0, "y" to -1.0, "durMs" to 0L, "dist" to 0.0) }
    }

    /**
     * Where each touch of [timesMs] happened, found from the picture: the screen reacts to a press at
     * once, in the spot that was pressed (a button lights up, a ripple spreads, "show taps" draws a
     * spot). A frame just before the touch is compared with the frames just after it, and the place is
     * the middle of the part that changed first. When the whole screen changes (a new page, a
     * scroll) or nothing does, the place stays unknown (-1) and only the moment is used.
     * "changeMs" is when the screen then changed for real (a new page, a keyboard, a scroll), looked
     * for until the next touch and at most [CHANGE_SCAN_MS] later; -1 when it did not. The mark of the
     * touch must be gone by then, or it would sit on the new screen.
     * Returns one map per time, in the same order, shaped like a scan result.
     */
    /**
     * Where each touch was, from the frames just after it (a pressed key, a ripple), and when the
     * screen really changed after it. Decodes each touch's window once ([LumaDecoder]); falls back to
     * the frame-by-frame reader when the phone's decoder cannot hand out its pictures.
     */
    fun locate(ctx: Context, uri: Uri, timesMs: List<Long>): List<Map<String, Any?>> {
        if (timesMs.isEmpty()) return emptyList()
        return try {
            val dots = try {
                android.provider.Settings.System.getInt(ctx.contentResolver, "show_touches", 0) == 1
            } catch (_: Exception) {
                false
            }
            LumaDecoder(ctx, uri).use { dec -> locateWith(dec, timesMs, dots) }
        } catch (e: Exception) {
            android.util.Log.w("TouchScan", "fast locate failed, frame by frame", e)
            locateFrameByFrame(ctx, uri, timesMs)
        }
    }

    /** The decoding-free part of [locate], on frames already decoded per window (unit tested). */
    internal fun locateWith(dec: WindowSource, timesMs: List<Long>, dots: Boolean = false): List<Map<String, Any?>> {
        val sorted = timesMs.sorted()
        return timesMs.map { t ->
            val next = sorted.firstOrNull { it > t } ?: Long.MAX_VALUE
            val until = minOf(t + CHANGE_SCAN_MS, next)
            // A press lights up within a few frames; what shows later (a toast, a spinner) is the app, not the finger.
            val reactUntil = t + REACT_WINDOW_MS
            val frames = dec.window((t - 90 - 400).coerceAtLeast(0), maxOf(until, reactUntil))
            if (frames.isEmpty()) throw IllegalStateException("no frames")
            val before = frames.lastOrNull { it.ms <= t - 90 } ?: frames.first()
            // What was already moving before the touch (a previous page still sliding, a blinking cursor)
            // is not the reaction to this touch.
            val pre = frames.lastOrNull { it.ms <= before.ms - 100 }
            val busy = if (pre != null && pre.w == before.w && pre.h == before.h) {
                BooleanArray(before.luma.size) { abs(pre.luma[it] - before.luma[it]) > REACT_DIFF }
            } else {
                null
            }
            var spot: DoubleArray? = null
            var fromDot = false
            var changeMs = -1L
            var transition = false
            // "Show taps" on: Android draws a small round dot right where the finger lands, in a single
            // frame step. That is exact, so it wins over any guess from how the app reacted.
            var prev: LumaDecoder.Frame? = null
            for (f in frames) {
                val p = prev
                prev = f
                if (!dots || f.ms <= t - 60 || f.ms > t + DOT_WINDOW_MS || p == null || p.w != f.w || p.h != f.h) continue
                val dot = patch(p.luma, f.luma, f.w, f.h)
                if (dot != null && dot[1] > BAR_TOP && dot[1] < 1 - BAR_BOTTOM) { spot = dot; fromDot = true; break }
            }
            for (f in frames) {
                if (f.ms <= t || f.w != before.w || f.h != before.h) continue
                if (spot == null && !transition && f.ms <= reactUntil) {
                    spot = reaction(before.luma, f.luma, f.w, f.h, busy)
                    // The first edge of a new page sliding in is not a press: it grows into a page change.
                    if (spot != null && frames.any { g ->
                            g.ms > f.ms && g.ms <= f.ms + GROW_MS && g.w == before.w && g.h == before.h &&
                                changedShare(before.luma, g.luma) > REACT_MAX
                        }
                    ) {
                        spot = null
                        transition = true
                    }
                }
                if (changeMs < 0 && f.ms < until &&
                    changedBlocks(before.luma, f.luma, f.w, f.h) >= SCREEN_CHANGE
                ) {
                    changeMs = f.ms
                }
                if ((spot != null || transition) && changeMs >= 0) break
            }
            // A swipe moves the page at once (within a frame or two of the finger landing); a tap only
            // changes the page after the finger lifts. A swipe also leaves no small spot, just motion.
            val swipe = (changeMs in (t + 1)..(t + SWIPE_CHANGE_MS)) || (spot == null && isScroll(frames, t))
            com.huluca.escreenrecorder.DiagLog.log(
                "locate",
                "t=$t swipe=$swipe frames=${frames.size} ${frames.first().ms}..${frames.last().ms} " +
                    "before=${before.ms} spot=${spot?.joinToString { "%.2f".format(it) }} change=$changeMs " +
                    "mean=${before.luma.average().toInt()} size=${before.w}x${before.h} " +
                    "maxDiff=${frames.maxOf { f -> if (f.luma.size != before.luma.size) 0 else f.luma.indices.count { abs(f.luma[it] - before.luma[it]) > REACT_DIFF } }}",
            )
            mapOf(
                "tMs" to t, "x" to (spot?.get(0) ?: -1.0), "y" to (spot?.get(1) ?: -1.0),
                "durMs" to 0L, "dist" to if (swipe) SWIPE_DIST else 0.0,
                "changeMs" to changeMs,
                // "dot": the spot of "show taps", exact. "react": guessed from what changed on screen.
                "via" to if (fromDot) "dot" else if (spot != null) "react" else "none",
            )
        }
    }

    /** A swipe is not a press: no small spot reacts, but the whole picture keeps moving right after the touch. */
    internal fun isScroll(frames: List<LumaDecoder.Frame>, t: Long): Boolean {
        val after = frames.filter { it.ms > t && it.ms <= t + SCROLL_WINDOW_MS }
        var moving = 0
        for (i in 1 until after.size) {
            val a = after[i - 1]
            val b = after[i]
            if (a.w == b.w && a.h == b.h && changedBlocks(a.luma, b.luma, a.w, a.h) >= SCREEN_CHANGE) moving++
        }
        return moving >= 2
    }

    private const val SWIPE_DIST = 0.1
    private const val SWIPE_CHANGE_MS = 120L
    private const val SCROLL_WINDOW_MS = 400L

    /** Frames of a time window; [LumaDecoder] in the app, a list in tests. */
    fun interface WindowSource {
        fun window(fromMs: Long, toMs: Long): List<LumaDecoder.Frame>
    }

    private fun LumaDecoder.use(block: (WindowSource) -> List<Map<String, Any?>>) = try {
        block(WindowSource { a, b -> window(a, b) })
    } finally {
        close()
    }

    private fun locateFrameByFrame(ctx: Context, uri: Uri, timesMs: List<Long>): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val sorted = timesMs.sorted()
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(ctx, uri)
            for (t in timesMs) {
                val before = frameLuma(mmr, (t - 90).coerceAtLeast(0))
                val bw = lastW
                val bh = lastH
                var spot: DoubleArray? = null
                var changeMs = -1L
                if (before != null) {
                    for (dt in LOCATE_OFFSETS) {
                        val after = frameLuma(mmr, t + dt) ?: continue
                        if (lastW == bw && lastH == bh) spot = reaction(before, after, bw, bh)
                        if (spot != null) break
                    }
                    val next = sorted.firstOrNull { it > t } ?: Long.MAX_VALUE
                    val until = minOf(t + CHANGE_SCAN_MS, next)
                    var dt = CHANGE_STEP_MS
                    while (t + dt < until) {
                        val after = frameLuma(mmr, t + dt)
                        if (after != null && lastW == bw && lastH == bh && changedBlocks(before, after, bw, bh) >= SCREEN_CHANGE) {
                            changeMs = t + dt
                            break
                        }
                        dt += CHANGE_STEP_MS
                    }
                }
                out.add(
                    mapOf(
                        "tMs" to t, "x" to (spot?.get(0) ?: -1.0), "y" to (spot?.get(1) ?: -1.0),
                        "durMs" to 0L, "dist" to 0.0, "changeMs" to changeMs,
                        "via" to if (spot != null) "react" else "none",
                    ),
                )
            }
        } catch (e: Exception) {
            android.util.Log.w("TouchScan", "locate failed", e)
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
        // A reader that failed early leaves the rest without a place.
        while (out.size < timesMs.size) {
            out.add(mapOf("tMs" to timesMs[out.size], "x" to -1.0, "y" to -1.0, "durMs" to 0L, "dist" to 0.0))
        }
        return out
    }

    // After a touch, the screen is looked at every [CHANGE_STEP_MS] for a real change: at least
    // [SCREEN_CHANGE] of the picture's blocks different from just before the touch (a pressed key or a
    // ripple is a few blocks).
    private const val CHANGE_SCAN_MS = 3000L
    private const val CHANGE_STEP_MS = 120L
    private const val SCREEN_CHANGE = 0.15

    // The picture is cut into blocks of BLOCK_W x BLOCK_H pixels (12 x 24 of them on the 108 x 240 scan); a
    // block changed when its pixels differ by [BLOCK_DIFF] on average. Counting blocks, not pixels, sees a
    // white page replaced by another white page with other text (few pixels, spread everywhere).
    private const val BLOCK_W = 9
    private const val BLOCK_H = 10
    private const val BLOCK_DIFF = 8

    /** The share (0..1) of the picture's blocks that changed between two frames of the same size. */
    internal fun changedBlocks(a: IntArray, b: IntArray, w: Int = W, h: Int = H): Double {
        if (a.size != b.size || a.size != w * h) return 0.0
        val cols = (w + BLOCK_W - 1) / BLOCK_W
        val rows = (h + BLOCK_H - 1) / BLOCK_H
        var changed = 0
        for (r in 0 until rows) for (c in 0 until cols) {
            var sum = 0L
            var n = 0
            for (y in r * BLOCK_H until minOf(h, (r + 1) * BLOCK_H)) {
                for (x in c * BLOCK_W until minOf(w, (c + 1) * BLOCK_W)) {
                    sum += abs(a[y * w + x] - b[y * w + x])
                    n++
                }
            }
            if (n > 0 && sum / n >= BLOCK_DIFF) changed++
        }
        return changed.toDouble() / (rows * cols)
    }

    // A press shows for a frame or two (a faint ripple on the key), about 250 ms after the touch on a phone
    // that records at 30 fps with encoder delay: look at every ~40 ms and take the first reaction.
    private val LOCATE_OFFSETS = LongArray(17) { 40L * (it + 1) }

    // The frame comes back with its own aspect ratio (not always exactly W x H): keep its real size.
    private var lastW = W
    private var lastH = H

    private fun frameLuma(mmr: MediaMetadataRetriever, ms: Long): IntArray? {
        val bmp = mmr.getScaledFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST, W, H) ?: return null
        lastW = bmp.width
        lastH = bmp.height
        val l = lumaOf(bmp)
        bmp.recycle()
        return l
    }

    /**
     * The middle of the biggest changed area between two frames, as fractions, when that area is a
     * part of the screen (not a page change: more than [REACT_MAX] of it) and not just noise.
     */
    /** The share (0..1) of pixels that changed, as [reaction] counts them. */
    internal fun changedShare(a: IntArray, b: IntArray): Double {
        if (a.size != b.size || a.isEmpty()) return 0.0
        var n = 0
        for (i in a.indices) if (abs(a[i] - b[i]) > REACT_DIFF) n++
        return n.toDouble() / a.size
    }

    internal fun reaction(a: IntArray, b: IntArray, w: Int = W, h: Int = H, busy: BooleanArray? = null): DoubleArray? {
        if (a.size != b.size || a.size != w * h) return null
        val changed = BooleanArray(a.size)
        var n = 0
        // The status bar (clock, icons, the recording chip) and the navigation bar change on their own.
        val top = (h * BAR_TOP).toInt() * w
        val bottom = (h * (1 - BAR_BOTTOM)).toInt() * w
        for (i in top until minOf(bottom, a.size)) {
            if (abs(a[i] - b[i]) > REACT_DIFF && (busy == null || !busy[i])) { changed[i] = true; n++ }
        }
        val share = n.toDouble() / a.size
        if (n < REACT_MIN || share > REACT_MAX) return null
        // The biggest connected area wins; small flecks elsewhere (a clock, an animation) are ignored.
        val seen = BooleanArray(a.size)
        val stack = IntArray(a.size)
        var bestArea = 0
        var bx = 0.0
        var by = 0.0
        for (s in a.indices) {
            if (!changed[s] || seen[s]) continue
            var sp = 0
            stack[sp++] = s
            seen[s] = true
            var area = 0
            var sx = 0L
            var sy = 0L
            while (sp > 0) {
                val p = stack[--sp]
                val px = p % w
                val py = p / w
                area++
                sx += px; sy += py
                if (px > 0 && changed[p - 1] && !seen[p - 1]) { seen[p - 1] = true; stack[sp++] = p - 1 }
                if (px < w - 1 && changed[p + 1] && !seen[p + 1]) { seen[p + 1] = true; stack[sp++] = p + 1 }
                if (py > 0 && changed[p - w] && !seen[p - w]) { seen[p - w] = true; stack[sp++] = p - w }
                if (py < h - 1 && changed[p + w] && !seen[p + w]) { seen[p + w] = true; stack[sp++] = p + w }
            }
            if (area > bestArea) {
                bestArea = area
                bx = (sx.toDouble() / area + 0.5) / w
                by = (sy.toDouble() / area + 0.5) / h
            }
        }
        return if (bestArea >= REACT_MIN) doubleArrayOf(bx, by) else null
    }

    // Low on purpose: the ripple of a pressed key is faint. The biggest connected area wins, which is the key
    // (the digit that appears after it is small), and the first frame with a reaction decides.
    private const val REACT_DIFF = 4
    private const val REACT_MIN = 20
    private const val REACT_MAX = 0.35
    private const val GROW_MS = 150L
    private const val DOT_WINDOW_MS = 300L
    private const val REACT_WINDOW_MS = 400L
    private const val BAR_TOP = 0.045
    private const val BAR_BOTTOM = 0.035

    private fun lumaOf(b: Bitmap): IntArray {
        val w = b.width
        val h = b.height
        val px = IntArray(w * h)
        b.getPixels(px, 0, w, 0, 0, w, h)
        return IntArray(px.size) {
            val c = px[it]
            (((c shr 16) and 0xFF) * 299 + ((c shr 8) and 0xFF) * 587 + (c and 0xFF) * 114) / 1000
        }
    }
}
