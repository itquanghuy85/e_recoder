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

    /**
     * The single small round patch that differs between two frames: its centre as fractions of the frame,
     * then its width and height in pixels; null when there is no such patch.
     */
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
            if (round) {
                best = doubleArrayOf((sx.toDouble() / area + 0.5) / w, (sy.toDouble() / area + 0.5) / h, bw.toDouble(), bh.toDouble())
            }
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

    /**
     * The touches seen as dots of "show taps" over the whole recording, for a video whose touches were not heard.
     * One forward pass over every frame: the frame-by-frame reader needed 3 minutes for 66 s of video, and
     * at 8 pictures a second it could miss a short tap.
     */
    internal fun dotTouches(dec: WindowSource, endMs: Long): List<Touch> {
        val patches = ArrayList<Triple<Long, Double, Double>>()
        val held = ArrayDeque<LumaDecoder.Frame>()
        fun look() {
            val p = held.removeFirst()
            val f = held.first()
            if (p.w != f.w || p.h != f.h) return
            val later = held.drop(1).filter { it.w == f.w && it.h == f.h && it.ms <= f.ms + LATER_MS }.map { it.luma }
            val dot = TouchDot.find(p.luma, f.luma, f.w, f.h, later) ?: return
            if (dot[1] <= BAR_TOP) return
            // The dot left another place in the same step: a finger already down moved on (the end of a swipe).
            val left = TouchDot.find(f.luma, p.luma, f.w, f.h)
            if (left != null && hypot((left[0] - dot[0]) * f.w, (left[1] - dot[1]) * f.h) > 2) return
            patches.add(Triple(f.ms, dot[0], dot[1]))
        }
        dec.strip(0, endMs, 0.0) { f ->
            if (held.isNotEmpty() && f.ms <= held.last().ms) return@strip
            held.addLast(f)
            while (held.size > 2 && f.ms > held[1].ms + LATER_MS) look()
        }
        while (held.size > 1) look()
        // The press that stopped the recording is not a step of what is shown.
        return chain(patches).filter { it.tMs < endMs - STOP_MS }
    }

    private const val LATER_MS = 70L
    private const val STOP_MS = 800L

    fun scan(ctx: Context, uri: Uri, durationMs: Long, mode: String): List<Map<String, Any?>> {
        if (mode == "dots") {
            try {
                return LumaDecoder(ctx, uri).use { dec -> dotTouches(dec, durationMs).map { it.toMap() } }
            } catch (e: Exception) {
                android.util.Log.w("TouchScan", "fast scan failed, frame by frame", e)
            }
        }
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
    fun locate(ctx: Context, uri: Uri, timesMs: List<Long>, missed: Boolean = false, showTaps: Boolean? = null): List<Map<String, Any?>> {
        if (timesMs.isEmpty()) return emptyList()
        return try {
            // [showTaps]: how it was when the video was made, if that is known; the switch may have moved since.
            val dots = showTaps ?: try {
                android.provider.Settings.System.getInt(ctx.contentResolver, "show_touches", 0) == 1
            } catch (_: Exception) {
                false
            }
            val endMs = if (missed && dots) durationOf(ctx, uri) else 0L
            LumaDecoder(ctx, uri).use { dec ->
                // Presses on the navigation bar are added at the end of the list.
                val more = if (endMs > 0) barTouches(dec, timesMs, endMs) else emptyList()
                val all = locateWith(dec, timesMs + more, dots)
                trusted(all.take(timesMs.size)) + all.drop(timesMs.size).filter { it["via"] == "dot" && it["dist"] == 0.0 && (it["y"] as Double) >= 1 - BAR_BOTTOM }
            }
        } catch (e: Exception) {
            android.util.Log.w("TouchScan", "fast locate failed, frame by frame", e)
            locateFrameByFrame(ctx, uri, timesMs)
        }
    }

    /**
     * Which of the places found for the heard touches are the finger's dot at all. "Show taps" can be on and still
     * leave no dot in the recording (seen on a Z Fold8, 25/12): then the few "dots" are bits of the app that look
     * like one, and a mark there shows the viewer a wrong place. So most touches must have one. The loose patch
     * only counts on a phone that draws its dot in another way: where no touch at all shows Android's own.
     */
    internal fun trusted(found: List<Map<String, Any?>>): List<Map<String, Any?>> {
        val shaped = found.count { it["via"] == "dot" && it["loose"] != true }
        val loose = found.count { it["via"] == "dot" && it["loose"] == true }
        val useLoose = shaped == 0 && loose >= found.size * MOST
        val drawn = found.size < FEW || useLoose || shaped >= found.size * SOME
        return found.map {
            if (it["via"] == "dot" && (!drawn || (it["loose"] == true && !useLoose))) it + ("via" to "react") else it
        }
    }

    private const val MOST = 0.6
    private const val SOME = 0.4
    private const val FEW = 5

    /**
     * Whether what looks like the dot at [dot], landed between [p] and [f], is one: a finger stays for a moment on a
     * page that has not changed yet. Seen on a Z Fold8: a see-through sheet that slides up over a bottom bar makes
     * the lit tab fade just like a dot appears, and "More" was marked on "Home". A blinking text cursor fits badly
     * too, but not at the edge of the picture, where a real dot is cut off.
     */
    private fun isFinger(f: LumaDecoder.Frame, dot: DoubleArray, later: List<IntArray>): Boolean {
        if (dot[4] < SURE_FIT && dot[0] in EDGE..1 - EDGE) return false
        if (later.isEmpty()) return true
        return later.any { changedBlocks(f.luma, it, f.w, f.h) < 0.05 }
    }

    private const val SURE_FIT = 0.75
    private const val EDGE = 0.04

    private fun durationOf(ctx: Context, uri: Uri): Long {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(ctx, uri)
            mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLong() ?: 0L
        } catch (_: Exception) {
            0L
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
    }

    /**
     * Android does not tell another app about touches on the navigation bar (Back, Home), so these are not
     * among the heard [timesMs]. The dot of "show taps" is looked for there over the whole recording.
     */
    internal fun barTouches(dec: WindowSource, timesMs: List<Long>, endMs: Long): List<Long> {
        if (endMs > SWEEP_MAX_MS) return emptyList()
        val out = ArrayList<Long>()
        var prev: LumaDecoder.Frame? = null
        dec.strip(0, endMs, 1 - 3 * BAR_BOTTOM) { f ->
            val p = prev
            if (p == null || f.ms > p.ms) prev = f
            if (p == null || f.ms <= p.ms || p.w != f.w || p.h != f.h || f.ms - p.ms > 1500) return@strip
            val dot = TouchDot.find(p.luma, f.luma, f.w, f.h, fromY = 1 - BAR_BOTTOM) ?: return@strip
            val t = f.ms - 20
            if (dot[4] >= BAR_FIT && timesMs.none { abs(it - t) < 250 } && (out.isEmpty() || t - out.last() >= 250)) out += t
        }
        return out
    }

    private const val SWEEP_MAX_MS = 15 * 60_000L
    private const val BAR_FIT = 0.75

    /** The decoding-free part of [locate], on frames already decoded per window (unit tested). */
    internal fun locateWith(dec: WindowSource, timesMs: List<Long>, dots: Boolean = false): List<Map<String, Any?>> {
        val sorted = timesMs.sorted()
        return timesMs.map { t ->
            val next = sorted.firstOrNull { it > t } ?: Long.MAX_VALUE
            val until = minOf(t + CHANGE_SCAN_MS, next)
            // A press lights up within a few frames; what shows later (a toast, a spinner) is the app, not the finger.
            val reactUntil = t + REACT_WINDOW_MS
            val frames = dec.window((t - 90 - QUIET_GAP_MS).coerceAtLeast(0), maxOf(until, reactUntil))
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
            var loose = false
            var finger = true
            var travelled = false
            var changeMs = -1L
            var transition = false
            // "Show taps" on: Android draws a small round dot right where the finger lands, in a single
            // frame step. That is exact, so it wins over any guess from how the app reacted.
            var dotMs = t
            val last = sorted.lastOrNull { it < t } ?: Long.MIN_VALUE / 2
            // The heard time can be a little late; the dot of the touch before must not be taken for this one.
            val dotFrom = maxOf(t - DOT_EARLY_MS, last + DOT_WINDOW_MS / 2).coerceAtMost(t - 60)
            var prev: LumaDecoder.Frame? = null
            for (f in frames) {
                val p = prev
                prev = f
                if (!dots || f.ms <= dotFrom || f.ms > t + DOT_WINDOW_MS || p == null || p.w != f.w || p.h != f.h) continue
                // The shape first: it also sees a pale dot on a white page, on text or on a row that lights up. The
                // loose patch is for phones that draw their dot in another way.
                val seenAgain = frames.filter { it.ms > f.ms && it.ms <= f.ms + 70 && it.w == f.w && it.h == f.h }
                val shaped = TouchDot.find(p.luma, f.luma, f.w, f.h, seenAgain.map { it.luma })
                val dot = shaped
                    ?: patch(p.luma, f.luma, f.w, f.h)?.takeIf { f.ms > t - 60 && it[1] < 1 - BAR_BOTTOM }
                if (dot != null && dot[1] > BAR_TOP) {
                    spot = dot
                    fromDot = true
                    loose = shaped == null
                    finger = shaped == null || isFinger(f, shaped, seenAgain.map { it.luma })
                    dotMs = f.ms
                    // Up to the next touch only: another finger's dot is not this one having moved.
                    val end = minOf(f.ms + FOLLOW_MS, if (next == Long.MAX_VALUE) next else next - 60)
                    val clean = beforeDot(frames, p, f, dot)
                    val after = untilLifted(clean, dot, frames.filter { it.ms > f.ms && it.ms <= end })
                    travelled = dotTravelled(clean, f, dot, after) || paleDotTravelled(clean, dot, after) ||
                        dotOnNewPage(clean, dot, frames.filter { it.ms > f.ms && it.ms <= minOf(f.ms + NEW_PAGE_MS, if (next == Long.MAX_VALUE) next else next - 60) }, f.ms + FOLLOW_MS)
                    break
                }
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
            // changes the page after the finger lifts. A swipe also leaves no small spot, just motion. With the
            // finger's dot in the picture, the dot says it: a swipe carries it away, a tap leaves it in place. A page
            // that opens at once is then no swipe, only one that scrolls up or down that early is.
            val quick = changeMs in (t + 1)..(t + SWIPE_CHANGE_MS)
            val swipe = travelled || (if (fromDot) scrolledAtOnce(frames, before, dotMs, spot) else quick) ||
                (spot == null && isScroll(frames, t))
            // Not a finger's dot, and not one that is moving away either: the place is not known.
            if (fromDot && !finger && !swipe) {
                fromDot = false
                spot = null
            }
            com.huluca.escreenrecorder.DiagLog.log(
                "locate",
                "t=$t swipe=$swipe dot=$fromDot travelled=$travelled frames=${frames.size} ${frames.first().ms}..${frames.last().ms} " +
                    "before=${before.ms} spot=${spot?.joinToString { "%.2f".format(it) }} change=$changeMs " +
                    "mean=${before.luma.average().toInt()} size=${before.w}x${before.h} " +
                    "maxDiff=${frames.maxOf { f -> if (f.luma.size != before.luma.size) 0 else f.luma.indices.count { abs(f.luma[it] - before.luma[it]) > REACT_DIFF } }}",
            )
            mapOf(
                "tMs" to t, "x" to (spot?.get(0) ?: -1.0), "y" to (spot?.get(1) ?: -1.0),
                "durMs" to 0L, "dist" to if (swipe) SWIPE_DIST else 0.0,
                "changeMs" to changeMs, "loose" to loose,
                // "dot": the spot of "show taps", exact. "react": guessed from what changed on screen.
                "via" to if (fromDot) "dot" else if (spot != null) "react" else "none",
            )
        }
    }

    /** The page moved up or down as one piece, and further still later, while a tap's finger would not be up yet. */
    private fun scrolledAtOnce(frames: List<LumaDecoder.Frame>, base: LumaDecoder.Frame, dotMs: Long, dot: DoubleArray?): Boolean {
        var far = 0
        for (f in frames) {
            if (f.ms <= dotMs || f.ms > dotMs + SWIPE_CHANGE_MS || f.w != base.w || f.h != base.h) continue
            if (changedBlocks(base.luma, f.luma, f.w, f.h) < SCREEN_CHANGE) continue
            val s = shiftOf(base.luma, f.luma, f.w, f.h) ?: continue
            if (s[1] == 0) continue
            // A keyboard sliding away under a finger that has not moved ("Confirm" pressed) is not a scroll.
            if (dot != null && TouchDot.isAt(base.luma, f.luma, f.w, f.h, dot)) continue
            if (far != 0 && s[1] * far > 0 && abs(s[1]) > abs(far)) return true
            if (far == 0) far = s[1]
        }
        return false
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

    /**
     * The picture to compare with: [p], the frame before the dot was seen in [f] at [dot], unless the dot is already
     * in it. A finger that moves at once is passed over in its first frame (its dot is not there in the next), and
     * with a dot in both pictures the swipe looked like a finger that lifted at once: it was marked as a tap.
     */
    private fun beforeDot(frames: List<LumaDecoder.Frame>, p: LumaDecoder.Frame, f: LumaDecoder.Frame, dot: DoubleArray): LumaDecoder.Frame {
        val early = frames.lastOrNull { it.ms <= f.ms - CLEAN_MS && it.w == f.w && it.h == f.h } ?: return p
        if (changedBlocks(early.luma, p.luma, f.w, f.h) >= PAGE_CHANGE) return p
        val had = TouchDot.find(early.luma, p.luma, f.w, f.h) ?: return p
        return if (hypot((had[0] - dot[0]) * f.w, (had[1] - dot[1]) * f.h) < NEAR_PX) early else p
    }

    private const val CLEAN_MS = 80L
    private const val NEAR_PX = 12.0

    /**
     * Whether the finger's dot, first seen in [first] at [dot], moved away in the frames [after] it. [base] is the
     * frame just before it landed. Without a clear answer: false (losing a real tap is as bad as marking a swipe).
     *
     * On a still page the dot is simply found again further off, and further still in a later frame; something
     * else that appears (a typed digit, a highlight) stays where it is. On a page that scrolls, the page's own
     * shift is undone first ([shiftOf]) and the dot must be found where the page would have carried it. A tap
     * that opens a sliding page moves the page too, but its dot stays behind or is gone.
     */
    internal fun dotTravelled(
        base: LumaDecoder.Frame,
        first: LumaDecoder.Frame,
        dot: DoubleArray,
        after: List<LumaDecoder.Frame>,
    ): Boolean {
        val w = base.w
        val h = base.h
        val x0 = dot[0] * w - 0.5
        val y0 = dot[1] * h - 0.5
        val side = max(dot[2], dot[3])
        val lx = Math.round(x0).toInt()
        val ly = Math.round(y0).toInt()
        val strength = residual(base.luma, first.luma, w, h, lx, ly, 0, 0)
        var far = 0.0
        var carried: IntArray? = null
        var looked = Long.MIN_VALUE / 2
        for (f in after) {
            if (f.w != w || f.h != h) continue
            val now = patch(base.luma, f.luma, w, h)
            if (now != null) {
                val d = hypot(now[0] * w - 0.5 - x0, now[1] * h - 0.5 - y0)
                if (max(now[2], now[3]) in side * 0.6..side * 1.5 && d >= MOVE_PX) {
                    val left = residual(base.luma, f.luma, w, h, lx, ly, 0, 0) < strength / 3
                    if (far > 0 && d >= far + 2 && left) return true
                    if (far == 0.0) far = d
                }
                continue
            }
            // Matching the page costs a few million comparisons: a frame every 60 ms is enough.
            if (f.ms - looked < 60) continue
            looked = f.ms
            val s = shiftOf(base.luma, f.luma, w, h) ?: continue
            val c = carried
            if (!dotCarried(base.luma, f.luma, w, h, lx, ly, s, strength)) continue
            if (c != null && s[0] * c[0] + s[1] * c[1] > 0 && abs(s[0] + s[1]) >= abs(c[0] + c[1]) + 2) return true
            if (c == null) carried = s
        }
        return false
    }

    /**
     * The frames of [after] while the finger can still be down: once the spot is gone and the page looks as it
     * did before the touch ([base]), the finger is up, and a page that slides away then was opened by a tap.
     */
    private fun untilLifted(base: LumaDecoder.Frame, dot: DoubleArray, after: List<LumaDecoder.Frame>): List<LumaDecoder.Frame> {
        val w = base.w
        val h = base.h
        var gone = 0
        for ((i, f) in after.withIndex()) {
            if (f.w != w || f.h != h) continue
            var elsewhere = 0
            // A phone's own, darker dot is not known by its shape: anything that stands out here is it.
            var here = 0
            for (p in f.luma.indices) {
                val d = abs(f.luma[p] - base.luma[p])
                if (d <= 6) continue
                if (hypot(p % w - dot[0] * w, p / w - dot[1] * h) > 9) elsewhere++ else if (d > DIFF) here++
            }
            val up = elsewhere < 12 && here < MIN_AREA && !TouchDot.isAt(base.luma, f.luma, w, h, dot) && TouchDot.find(base.luma, f.luma, w, h) == null
            gone = if (up) gone + 1 else 0
            if (gone == 2) return after.take(i)
        }
        return after
    }

    /**
     * The same question for the pale spot on a white page, which [patch] does not see: it left its place and is
     * found by its shape further off, twice, on the page as it lies then (scrolled along or not). Bits of a moving
     * page look like the spot here and there, so both finds must lie on one way out from where it landed, the
     * second no nearer than the first, and a page that moves must move that same way.
     */
    internal fun paleDotTravelled(base: LumaDecoder.Frame, dot: DoubleArray, after: List<LumaDecoder.Frame>): Boolean {
        val w = base.w
        val h = base.h
        var first: DoubleArray? = null
        for (f in after) {
            if (f.w != w || f.h != h) continue
            if (TouchDot.isAt(base.luma, f.luma, w, h, dot)) continue
            var way: IntArray? = null
            var now = TouchDot.find(base.luma, f.luma, w, h)
            if (now == null) {
                val s = shiftOf(base.luma, f.luma, w, h) ?: continue
                // Between two whole pixels the page itself is blurred and hides the spot; another frame fits better.
                if (s[2] > 2) continue
                val moved = IntArray(w * h) {
                    val x = it % w - s[0]
                    val y = it / w - s[1]
                    if (x in 0 until w && y in 0 until h) base.luma[y * w + x] else f.luma[it]
                }
                now = TouchDot.find(moved, f.luma, w, h)
                way = s
            }
            if (now == null) continue
            val dx = (now[0] - dot[0]) * w
            val dy = (now[1] - dot[1]) * h
            val far = hypot(dx, dy)
            if (far < MOVE_PX || (way != null && !sameWay(dx, dy, way[0].toDouble(), way[1].toDouble()))) continue
            val one = first
            if (one != null && far >= hypot(one[0], one[1]) && sameWay(dx, dy, one[0], one[1])) return true
            if (one == null) first = doubleArrayOf(dx, dy)
        }
        return false
    }

    /**
     * The same question when the page changed under the finger at once: nothing can be compared with [base] any
     * more, so the dot is looked for as what stands out against the picture a few frames LATER, when it has gone
     * on. Twice, on one way out, the second no nearer than the first. Seen on an A55: a swipe that landed 58 ms
     * before a new page came in was marked as a press in front of it.
     */
    internal fun dotOnNewPage(base: LumaDecoder.Frame, dot: DoubleArray, after: List<LumaDecoder.Frame>, untilMs: Long): Boolean {
        val w = base.w
        val h = base.h
        val same = after.filter { it.w == w && it.h == h }
        var first: DoubleArray? = null
        for ((i, f) in same.withIndex()) {
            if (f.ms > untilMs) break
            if (changedBlocks(base.luma, f.luma, w, h) < SCREEN_CHANGE) continue
            val now = same.subList(minOf(i + 2, same.size), minOf(i + 7, same.size))
                .firstNotNullOfOrNull { TouchDot.find(it.luma, f.luma, w, h) } ?: continue
            val dx = (now[0] - dot[0]) * w
            val dy = (now[1] - dot[1]) * h
            val far = hypot(dx, dy)
            if (far < MOVE_PX) continue
            val one = first
            if (one != null && far >= hypot(one[0], one[1]) - 1 && sameWay(dx, dy, one[0], one[1])) return true
            if (one == null) first = doubleArrayOf(dx, dy)
        }
        return false
    }

    private const val NEW_PAGE_MS = 1500L

    /** Whether two moves point the same way, give or take 30 degrees. */
    private fun sameWay(ax: Double, ay: Double, bx: Double, by: Double): Boolean =
        ax * bx + ay * by >= 0.87 * hypot(ax, ay) * hypot(bx, by)

    /** The mean difference of a 7 x 7 square of [b] around ([cx], [cy]) from [a] moved by ([sx], [sy]). */
    private fun residual(a: IntArray, b: IntArray, w: Int, h: Int, cx: Int, cy: Int, sx: Int, sy: Int): Double {
        var sum = 0L
        var n = 0
        for (y in cy - 3..cy + 3) for (x in cx - 3..cx + 3) {
            val ax = x - sx
            val ay = y - sy
            if (x !in 0 until w || y !in 0 until h || ax !in 0 until w || ay !in 0 until h) continue
            sum += abs(b[y * w + x] - a[ay * w + ax])
            n++
        }
        return if (n < 25) 0.0 else sum.toDouble() / n
    }

    /**
     * With the page's shift [s] undone, the dot is what is left over: near where the page carried it (the page
     * starts a little after the finger, so up to 4 px further on), and not where it landed.
     */
    private fun dotCarried(a: IntArray, b: IntArray, w: Int, h: Int, lx: Int, ly: Int, s: IntArray, strength: Double): Boolean {
        val ux = Integer.signum(s[0])
        val uy = Integer.signum(s[1])
        var there = 0.0
        for (along in 0..4) for (across in -3..3) {
            val x = lx + s[0] + ux * along + abs(uy) * across
            val y = ly + s[1] + uy * along + abs(ux) * across
            there = max(there, residual(a, b, w, h, x, y, s[0], s[1]))
        }
        return there >= strength * 0.6 && there >= 2.0 * s[2] &&
            residual(a, b, w, h, lx, ly, s[0], s[1]) <= there / 2
    }

    /**
     * How far the page moved from [a] to [b], as (dx, dy, what is left when it is undone), up or down or
     * sideways; null when it did not move as one piece. Every block of [a] that changed and has something in it
     * looks for itself in [b]; most must agree. New content (another page, a keyboard) finds nothing.
     */
    internal fun shiftOf(a: IntArray, b: IntArray, w: Int, h: Int): IntArray? {
        val blocks = ArrayList<IntArray>()
        val zero = ArrayList<Int>()
        for (y in (h * BAR_TOP).toInt()..(h * (1 - BAR_BOTTOM)).toInt() - BLOCK_H step BLOCK_H) {
            for (x in 0..w - BLOCK_W step BLOCK_W) {
                var lo = 255
                var hi = 0
                for (yy in y until y + BLOCK_H) for (xx in x until x + BLOCK_W) {
                    val v = a[yy * w + xx]
                    if (v < lo) lo = v
                    if (v > hi) hi = v
                }
                if (hi - lo < DIFF) continue
                val still = blockError(a, b, w, h, x, y, 0, 0, Int.MAX_VALUE)
                if (still < BLOCK_DIFF * BLOCK_W * BLOCK_H) continue
                blocks += intArrayOf(x, y)
                zero += still
            }
        }
        if (blocks.size < MIN_VOTES) return null
        var best: IntArray? = null
        var bestVotes = 0
        for (vertical in booleanArrayOf(true, false)) {
            val reach = if (vertical) 40 else 30
            val found = IntArray(blocks.size)
            val errs = IntArray(blocks.size)
            val votes = IntArray(2 * reach + 1)
            for ((i, p) in blocks.withIndex()) {
                var low = zero[i] / 2
                // Nearest first: rows of one height match at several distances, and the smallest is the move.
                for (d in 1..reach) for (s in intArrayOf(d, -d)) {
                    val e = if (vertical) blockError(a, b, w, h, p[0], p[1], 0, s, low) else blockError(a, b, w, h, p[0], p[1], s, 0, low)
                    if (e < low) {
                        low = e
                        found[i] = s
                        errs[i] = e
                    }
                }
                if (found[i] != 0) votes[found[i] + reach]++
            }
            val top = votes.indices.maxByOrNull { votes[it] } ?: continue
            val s = top - reach
            val agree = blocks.indices.filter { found[it] != 0 && abs(found[it] - s) <= 1 }
            if (abs(s) < 3 || agree.size <= bestVotes || agree.size < MIN_VOTES || agree.size < blocks.size * 0.6) continue
            bestVotes = agree.size
            val left = agree.map { errs[it] }.sorted()[agree.size / 2] / (BLOCK_W * BLOCK_H)
            best = if (vertical) intArrayOf(0, s, left) else intArrayOf(s, 0, left)
        }
        return best
    }

    /** Summed difference between a block of [a] and the same block of [b] moved by ([sx], [sy]); gives up at [limit]. */
    private fun blockError(a: IntArray, b: IntArray, w: Int, h: Int, x: Int, y: Int, sx: Int, sy: Int, limit: Int): Int {
        if (x + sx < 0 || x + sx + BLOCK_W > w || y + sy < 0 || y + sy + BLOCK_H > h) return Int.MAX_VALUE
        var sum = 0
        for (yy in y until y + BLOCK_H) {
            for (xx in x until x + BLOCK_W) sum += abs(a[yy * w + xx] - b[(yy + sy) * w + xx + sx])
            if (sum >= limit) return sum
        }
        return sum
    }

    // The dot is followed this long after it lands: a slow swipe has gone well past the touch slop by then.
    private const val FOLLOW_MS = 600L

    // 5 of 108 px is about 18 dp on a phone: past what a trembling finger does (Android's touch slop is 8 dp).
    private const val MOVE_PX = 5.0

    // Fewer blocks than this agreeing on a shift is a detail moving, not the page.
    private const val MIN_VOTES = 8

    private const val SWIPE_DIST = 0.1
    private const val SWIPE_CHANGE_MS = 120L
    private const val SCROLL_WINDOW_MS = 400L

    /** Frames of a time window; [LumaDecoder] in the app, a list in tests. */
    fun interface WindowSource {
        fun window(fromMs: Long, toMs: Long): List<LumaDecoder.Frame>

        /** The frames one by one, of which only the part below [fromY] (a share of the height) is needed. */
        fun strip(fromMs: Long, toMs: Long, fromY: Double, use: (LumaDecoder.Frame) -> Unit) = window(fromMs, toMs).forEach(use)
    }

    private fun LumaDecoder.use(block: (WindowSource) -> List<Map<String, Any?>>) = try {
        val dec = this
        block(object : WindowSource {
            override fun window(fromMs: Long, toMs: Long) = dec.window(fromMs, toMs)
            override fun strip(fromMs: Long, toMs: Long, fromY: Double, use: (LumaDecoder.Frame) -> Unit) = dec.each(fromMs, toMs, fromY, use)
        })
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
    private const val DOT_EARLY_MS = 160L

    // A page that stands still gives one frame every 500 ms: look back far enough to have the one before the touch.
    private const val QUIET_GAP_MS = 750L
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
