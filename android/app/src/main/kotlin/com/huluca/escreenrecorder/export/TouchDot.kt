package com.huluca.escreenrecorder.export

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.hypot

/**
 * Finds the spot that Android's "Show taps" draws, by its shape: a see-through white disc with a thin grey
 * rim, or on newer Samsung phones a slightly smaller one with a thin, almost solid blue rim ([ONE_UI_ALPHA]).
 * What the picture must become where it lands is known exactly from the picture before it, so it is
 * also found where it barely shows (a white page), on top of text, and while the row under it lights up.
 */
internal object TouchDot {
    // Opacity and brightness of the spot from its middle outwards, every 1/40 of its image's width.
    private val ALPHA = doubleArrayOf(
        .574, .576, .583, .592, .604, .617, .634, .652, .667, .685, .701, .718, .693, .537, .359, .207, .120, .066, .029, .013, 0.0,
    )
    private val LUMA = doubleArrayOf(
        255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 255.0, 248.0, 177.0, 171.0, 218.0, 251.0,
        255.0, 255.0, 255.0, 255.0,
    )

    // Measured on a Z Fold8 (26/12): (new - old) on white, green, red and text gives an even 60 % white disc with a
    // rim 1 dp thin. On a white page only the rim shows, and Android's own shape does not fit it: taps on white
    // cards and menus got no mark. Same 1/40 steps.
    private val ONE_UI_ALPHA = doubleArrayOf(
        .595, .595, .595, .595, .595, .595, .595, .595, .595, .595, .595, .85, .90, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    )
    private val ONE_UI_LUMA = DoubleArray(21) { if (it <= 10) 255.0 else if (it == 11) 210.0 else 200.0 }

    // The image is 33 dp wide; phones are 360 to 430 dp wide. In pixels of a scan ([LumaDecoder.scanSize]):
    private val SIZES = doubleArrayOf(8.4, 9.7)
    private const val R = 6
    private const val SIDE = 2 * R + 1

    // How much of the change in the window the spot must explain, now and in the frames that follow.
    private const val FIT = 0.62
    private const val FIT_LATER = 0.4
    private const val ROUGH_FIT = 0.12
    private const val CANDIDATES = 60

    // The change must be worth this much (mean square): less is compression noise.
    private const val MIN_ENERGY = 6.0

    private class Shape(val a: DoubleArray, val al: DoubleArray)

    private fun shape(size: Double, dx: Double, dy: Double, alpha: DoubleArray, luma: DoubleArray): Shape {
        val a = DoubleArray(SIDE * SIDE)
        val al = DoubleArray(SIDE * SIDE)
        for (y in 0 until SIDE) for (x in 0 until SIDE) {
            for (sy in 0..4) for (sx in 0..4) {
                val r = hypot(x - R - dx + (sx - 2) / 5.0, y - R - dy + (sy - 2) / 5.0) / size * 40
                val i = floor(r).toInt()
                if (i >= alpha.size - 1) continue
                val k = r - i
                val al1 = alpha[i] * (1 - k) + alpha[i + 1] * k
                a[y * SIDE + x] += al1 / 25
                al[y * SIDE + x] += al1 * (luma[i] * (1 - k) + luma[i + 1] * k) / 25
            }
        }
        return Shape(a, al)
    }

    private val KINDS = listOf(ALPHA to LUMA, ONE_UI_ALPHA to ONE_UI_LUMA)

    /** Per kind and size, the shape on a grid of thirds of a pixel; [0] of each is the centred one. */
    private val shapes: Array<Array<Shape>> by lazy {
        val steps = listOf(0.0, -0.33, 0.33)
        Array(KINDS.size * SIZES.size) { s ->
            val (alpha, luma) = KINDS[s / SIZES.size]
            Array(9) { shape(SIZES[s % SIZES.size], steps[it % 3], steps[it / 3], alpha, luma) }
        }
    }

    /** One middle size per kind on a grid of half pixels, for the first look over the whole picture. */
    private val halves: Array<Shape> by lazy { Array(4 * KINDS.size) { shape(SIZES.average(), (it % 2) * 0.5, (it / 2 % 2) * 0.5, KINDS[it / 4].first, KINDS[it / 4].second) } }

    /**
     * How well "[a] plus the spot at ([cx], [cy])" gives [b]: 1 = exactly, 0 or less = no better than nothing.
     * An even change of the whole window (a highlighted row) is left out. The spot's own pixels must have changed:
     * a round icon whose row stops being highlighted stands out just like it, but only the row around it changed.
     */
    private fun fit(a: IntArray, b: IntArray, w: Int, h: Int, cx: Int, cy: Int, s: Shape): Double {
        // How much the ground under the spot changed (the row lights up): seen around it, where it does not reach.
        var ground = 0.0
        var gn = 0
        for (y in -R..R) for (x in -R..R) {
            if (s.a[(y + R) * SIDE + x + R] > 0.01) continue
            val yy = cy + y
            val xx = cx + x
            if (yy !in 0 until h || xx !in 0 until w) continue
            ground += b[yy * w + xx] - a[yy * w + xx]
            gn++
        }
        if (gn > 0) ground /= gn
        var n = 0
        var middle = 0
        var same = 0
        var d1 = 0.0; var d2 = 0.0; var e1 = 0.0; var e2 = 0.0; var p1 = 0.0; var p2 = 0.0
        for (y in -R..R) {
            val yy = cy + y
            if (yy !in 0 until h) continue
            for (x in -R..R) {
                val xx = cx + x
                if (xx !in 0 until w) continue
                val i = yy * w + xx
                val k = (y + R) * SIDE + x + R
                val d = (b[i] - a[i]).toDouble()
                val p = s.al[k] - s.a[k] * (a[i] + ground)
                val e = d - p
                if (s.a[k] > 0.5) {
                    middle++
                    if (abs(d) <= 2) same++
                }
                d1 += d; d2 += d * d; e1 += e; e2 += e * e; p1 += p; p2 += p * p
                n++
            }
        }
        if (same > middle * 0.7) return 0.0
        val moved = d2 - d1 * d1 / n
        if (moved / n < MIN_ENERGY || (p2 - p1 * p1 / n) / n < MIN_ENERGY) return 0.0
        return 1 - (e2 - e1 * e1 / n) / moved
    }

    /** Whether the spot still sits at [dot] (as [find] gave it), [a] being the picture before it landed. */
    fun isAt(a: IntArray, b: IntArray, w: Int, h: Int, dot: DoubleArray): Boolean {
        val x = (dot[0] * w).toInt()
        val y = (dot[1] * h).toInt()
        for (cy in y - 1..y + 1) for (cx in x - 1..x + 1) {
            // The thin rim of One UI's spot misses a middle size: each real size is tried too.
            for (s in halves) if (fit(a, b, w, h, cx, cy, s) >= FIT_LATER) return true
            for (z in shapes) if (fit(a, b, w, h, cx, cy, z[0]) >= FIT_LATER) return true
        }
        return false
    }

    /** The share of the picture's blocks where something else is drawn now; one that only got lighter or darker is not. */
    private fun moving(a: IntArray, b: IntArray, w: Int, h: Int): Double {
        var changed = 0
        var blocks = 0
        for (y in 0..h - BLOCK step BLOCK) for (x in 0..w - BLOCK step BLOCK) {
            var sum = 0
            for (yy in y until y + BLOCK) for (xx in x until x + BLOCK) sum += b[yy * w + xx] - a[yy * w + xx]
            val mean = sum / (BLOCK * BLOCK)
            var off = 0
            for (yy in y until y + BLOCK) for (xx in x until x + BLOCK) off += abs(b[yy * w + xx] - a[yy * w + xx] - mean)
            if (off >= 4 * BLOCK * BLOCK) changed++
            blocks++
        }
        return changed.toDouble() / blocks
    }

    private const val BLOCK = 9
    private const val MOVING = 0.1
    private const val CORNER = 0.07

    /**
     * Where the spot landed between [a] and [b]: its centre as fractions of the frame, then its size in
     * pixels; null when there is none. [later] are the next frames: the spot must still be there in the first
     * of them that did not change as a whole.
     */
    fun find(a: IntArray, b: IntArray, w: Int, h: Int, later: List<IntArray> = emptyList(), fromY: Double = 0.0): DoubleArray? {
        if (a.size != b.size || a.size != w * h) return null
        // On a page that slides or opens, bits of text look like the spot everywhere: no place is better than a wrong one.
        if (moving(a, b, w, h) >= MOVING) return null
        val all = shapes
        // The rim is one pixel thin: half a pixel off, the right place scores little more than a wrong one. So
        // the best few places are all looked at again in thirds of a pixel.
        val rough = ArrayList<Triple<Double, Int, Int>>()
        for (cy in maxOf(2, (h * fromY).toInt()) until h - 1) for (cx in 1 until w - 1) {
            // The screen's rounded corners look like the rim when a page opens behind them.
            if ((cx < w * CORNER || cx > w * (1 - CORNER)) && (cy < h * CORNER / 2 || cy > h * (1 - CORNER / 2))) continue
            // Where nothing changed there is no spot; most of the picture ends here.
            var c = 0
            for (y in -3..3) for (x in -3..3) {
                val yy = cy + y
                val xx = cx + x
                if (yy in 0 until h && xx in 0 until w && abs(b[yy * w + xx] - a[yy * w + xx]) >= 3) c++
            }
            if (c < 10) continue
            val f = halves.maxOf { fit(a, b, w, h, cx, cy, it) }
            if (f > ROUGH_FIT) rough += Triple(f, cx, cy)
        }
        var best = 0.0
        var bx = 0; var by = 0; var bs = all[0][0]; var size = 0; var sub = 0
        for ((_, cx, cy) in rough.sortedByDescending { it.first }.take(CANDIDATES)) {
            for (z in all.indices) for (k in 0..8) {
                val f = fit(a, b, w, h, cx, cy, all[z][k])
                if (f > best) { best = f; bx = cx; by = cy; bs = all[z][k]; size = z; sub = k }
            }
        }
        if (best < FIT) return null
        val next = later.firstOrNull { it.size == a.size }
        if (next != null && TouchScan.changedBlocks(b, next, w, h) < 0.05) {
            var still = 0.0
            for (y in by - 2..by + 2) for (x in bx - 2..bx + 2) still = maxOf(still, fit(a, next, w, h, x, y, bs))
            if (still < FIT_LATER) return null
        }
        val steps = doubleArrayOf(0.0, -0.33, 0.33)
        val side = SIZES[size % SIZES.size] * 0.75
        return doubleArrayOf((bx + steps[sub % 3] + 0.5) / w, (by + steps[sub / 3] + 0.5) / h, side, side, best)
    }
}
