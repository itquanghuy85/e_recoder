package com.huluca.escreenrecorder.export

import kotlin.math.abs
import kotlin.math.hypot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Automatic marks after a clean recording: the pale "Show taps" spot is found where it hardly shows. */
class TouchDotTest {
    private val w = TouchScan.W
    private val h = TouchScan.H

    /** Android's spot: a see-through white disc with a thin grey rim, centred at ([cx], [cy]) in scan pixels. */
    private fun IntArray.spot(cx: Double, cy: Double, r: Double = 2.8) = copyOf().also { out ->
        for (y in 0 until h) for (x in 0 until w) {
            var a = 0.0
            var l = 0.0
            for (sy in 0..9) for (sx in 0..9) {
                val d = hypot(x + (sx + 0.5) / 10 - cx, y + (sy + 0.5) / 10 - cy) / r
                val (al, lu) = when {
                    d < 0.93 -> 0.65 to 255.0
                    d < 1.1 -> 0.45 to 175.0
                    d < 1.25 -> 0.15 to 235.0
                    else -> 0.0 to 0.0
                }
                a += al / 100
                l += al * lu / 100
            }
            out[y * w + x] = (this[y * w + x] * (1 - a) + l).toInt()
        }
    }

    private fun flat(luma: Int) = IntArray(w * h) { luma }

    private fun text() = IntArray(w * h) { val x = it % w; val y = it / w; if (y % 9 < 3 && (x * 7 + y / 9 * 5) % 11 < 6) 60 else 245 }

    private fun assertAt(cx: Double, cy: Double, a: IntArray, b: IntArray) {
        val d = TouchDot.find(a, b, w, h, listOf(b))
        assertNotNull("not found at $cx,$cy", d)
        assertTrue("x ${d!![0] * w} for $cx", abs(d[0] * w - cx) < 1.5)
        assertTrue("y ${d[1] * h} for $cy", abs(d[1] * h - cy) < 1.5)
    }

    @Test
    fun `the spot is found on white, grey and dark pages, wherever it falls between pixels`() {
        for (luma in listOf(255, 242, 128, 20)) for (o in listOf(0.0, 0.25, 0.5, 0.75)) {
            assertAt(50 + o, 120 + o, flat(luma), flat(luma).spot(50 + o, 120 + o))
        }
    }

    @Test
    fun `the spot is found on text, at the edge and on the navigation bar`() {
        for ((x, y) in listOf(40.3 to 100.6, 2.8 to 150.0, 79.2 to 234.4)) assertAt(x, y, text(), text().spot(x, y))
    }

    @Test
    fun `the spot is found while its row lights up`() {
        val row = flat(248).also { for (y in 172 until 192) for (x in 0 until w) it[y * w + x] = 225 }
        assertAt(50.0, 182.0, flat(248), row.spot(50.0, 182.0))
    }

    @Test
    fun `a change that is no spot is not taken for one`() {
        val a = flat(245)
        val square = a.copyOf().also { for (y in 100..112) for (x in 40..60) it[y * w + x] = 200 }
        assertNull(TouchDot.find(a, square, w, h))
        assertNull(TouchDot.find(a, text(), w, h))
        assertNull(TouchDot.find(text(), a, w, h))
        // The spot going away is not a spot landing.
        assertNull(TouchDot.find(a.spot(50.0, 120.0), a, w, h))
        assertNull(TouchDot.find(a, a, w, h))
        assertNull(TouchDot.find(IntArray(10), IntArray(12), w, h))
    }

    @Test
    fun `a spot that is gone in the next frame of a still page is a flicker`() {
        assertNull(TouchDot.find(flat(245), flat(245).spot(50.0, 120.0), w, h, listOf(flat(245))))
    }

    @Test
    fun `a page that opens at once under a resting spot is a tap with its place`() {
        val frames = (0L..3000L step 33).map { ms ->
            val page = if (ms >= 1090) text() else flat(245)
            LumaDecoder.Frame(ms, if (ms in 1025..1200) page.spot(8.0, 21.4) else page, w, h)
        }
        for (heard in listOf(920L, 1000L, 1100L)) {
            val r = TouchScan.locateWith(TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }, listOf(heard), dots = true).first()
            assertEquals("dot", r["via"])
            assertEquals(0.0, r["dist"] as Double, 0.0)
            assertEquals(8.0 / w, r["x"] as Double, 0.015)
        }
    }

    private fun film(draw: (Long) -> IntArray) = (0L..4000L step 33).map { LumaDecoder.Frame(it, draw(it), w, h) }

    private fun source(frames: List<LumaDecoder.Frame>) = TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }

    @Test
    fun `a pale spot dragged over a page that does not scroll is a swipe`() {
        val frames = film { ms -> if (ms in 1025..1700) flat(242).spot(54.0, 170.0 - (ms - 1025) * 0.06) else flat(242) }
        val r = TouchScan.locateWith(source(frames), listOf(1000L), dots = true).first()
        assertTrue("dist ${r["dist"]}", (r["dist"] as Double) >= 0.05)
    }

    @Test
    fun `a pale spot that rests, then a page opens, is a tap`() {
        val frames = film { ms -> val p = if (ms >= 1300) text() else flat(242); if (ms in 1025..1250) p.spot(54.0, 170.0) else p }
        val r = TouchScan.locateWith(source(frames), listOf(1000L), dots = true).first()
        assertEquals("dot", r["via"])
        assertEquals(0.0, r["dist"] as Double, 0.0)
    }

    @Test
    fun `a page that stands still gives few pictures and its touch is still found`() {
        val frames = listOf(0L, 500L, 1025L, 1058L, 1200L, 1700L, 2200L).map { ms ->
            LumaDecoder.Frame(ms, if (ms in 1025L..1100L) flat(242).spot(54.0, 100.0) else flat(242), w, h)
        }
        assertEquals("dot", TouchScan.locateWith(source(frames), listOf(1100L), dots = true).first()["via"])
    }

    @Test
    fun `presses on the navigation bar that nobody reported are found, others are left to the reports`() {
        val frames = film { ms ->
            when (ms) {
                in 1025..1120 -> flat(242).spot(78.0, 234.0)
                in 2025..2120 -> flat(242).spot(50.0, 100.0)
                in 3025..3120 -> flat(242).spot(54.0, 234.0)
                else -> flat(242)
            }
        }
        val found = TouchScan.barTouches(source(frames), listOf(2000L, 3010L), 4000)
        assertEquals(1, found.size)
        assertEquals(1010.0, found[0].toDouble(), 40.0)
    }

    @Test
    fun `our own still frame has the right colours and a wrong picture is noticed`() {
        assertEquals(0xFFFFFFFF.toInt(), FrameGrabber.rgb(235, 128, 128, bt601 = false, full = false))
        assertEquals(0xFF000000.toInt(), FrameGrabber.rgb(16, 128, 128, bt601 = false, full = false))
        val red = FrameGrabber.rgb(63, 102, 240, bt601 = false, full = false)
        assertTrue("red ${Integer.toHexString(red)}", (red shr 16 and 255) > 250 && (red shr 8 and 255) < 5 && (red and 255) < 5)
        val a = IntArray(7200) { if (it % 7 == 0) 60 else 240 }
        assertTrue(FrameGrabber.differ(a, IntArray(7200) { 240 }))
        assertTrue(!FrameGrabber.differ(a, IntArray(7200) { a[it] + 6 }))
    }

    @Test
    fun `a page that slides sideways after the finger went up is a tap`() {
        val page = { s: Int -> IntArray(w * h) { val x = it % w - s; val y = it / w; if (x < 0) 90 else if (y % 11 < 3 && (x * 5 + y / 11 * 7) % 13 < 6) 70 else 243 } }
        val frames = (0L..3000L step 16).map { ms ->
            val p = page(if (ms < 1290) 0 else minOf(w - 1, ((ms - 1290) / 16 * 3).toInt()))
            LumaDecoder.Frame(ms, if (ms in 1020..1180) p.spot(8.0, 21.5) else p, w, h)
        }
        for (heard in listOf(900L, 1000L, 1120L)) {
            val r = TouchScan.locateWith(source(frames), listOf(heard), dots = true).first()
            assertEquals("dot", r["via"])
            assertEquals("heard $heard", 0.0, r["dist"] as Double, 0.0)
        }
    }

    @Test
    fun `a wide or lying screen is looked at so that a dot keeps its size`() {
        assertEquals(108 to 240, LumaDecoder.scanSize(1080, 2400))
        assertEquals(108 to 240, LumaDecoder.scanSize(720, 1600))
        assertEquals(240 to 108, LumaDecoder.scanSize(2400, 1080))
        assertEquals(216 to 240, LumaDecoder.scanSize(1080, 1198))
        assertEquals(103 to 240, LumaDecoder.scanSize(1080, 2520))
        assertEquals(216 to 346, LumaDecoder.scanSize(1200, 1920))
    }

    @Test
    fun `a pale spot is found on a white page of a foldable's inner screen and on a lying phone`() {
        for ((fw, fh) in listOf(216 to 240, 240 to 108)) {
            val a = IntArray(fw * fh) { 242 }
            val b = a.copyOf()
            // The spot of the upright scan, copied to the middle of the wider one.
            val s = flat(242).spot(54.3, 54.6)
            for (y in 44..64) for (x in 44..64) b[y * fw + x + 30] = s[y * w + x]
            val d = TouchDot.find(a, b, fw, fh, listOf(b))
            assertNotNull("$fw x $fh", d)
            assertEquals(84.3, d!![0] * fw, 1.0)
            assertEquals(54.6, d[1] * fh, 1.0)
        }
    }

    @Test
    fun `a round icon whose row stops being highlighted is no spot`() {
        // The icon as recorded on a Galaxy Z Fold, in its highlighted row and after.
        val lit = listOf(
            listOf(51, 55, 101, 129, 124, 75, 51, 51), listOf(56, 161, 180, 180, 181, 180, 108, 48),
            listOf(124, 183, 190, 193, 184, 186, 183, 67), listOf(169, 183, 190, 226, 211, 186, 183, 105),
            listOf(172, 184, 196, 240, 219, 195, 182, 108), listOf(136, 182, 194, 193, 188, 187, 184, 76),
            listOf(67, 175, 181, 183, 180, 180, 132, 48), listOf(50, 68, 126, 155, 150, 101, 52, 51),
        )
        val plain = listOf(
            listOf(0, 6, 71, 108, 101, 36, 0, 0), listOf(13, 151, 180, 180, 181, 179, 77, 3),
            listOf(104, 183, 190, 193, 184, 186, 182, 27), listOf(164, 183, 190, 226, 211, 186, 183, 79),
            listOf(170, 184, 196, 240, 219, 195, 182, 84), listOf(120, 182, 194, 193, 188, 187, 184, 41),
            listOf(28, 171, 181, 183, 180, 180, 112, 6), listOf(1, 23, 108, 146, 137, 73, 1, 1),
        )
        fun page(row: Int, icon: List<List<Int>>) = flat(0).also { p ->
            for (y in 110 until 130) for (x in 6 until w) p[y * w + x] = row
            for (y in 0..7) for (x in 0..7) p[(116 + y) * w + 16 + x] = icon[y][x]
        }
        val still = page(0, plain)
        assertNull(TouchDot.find(page(51, lit), still, w, h))
        // A finger that lands on that very icon is still seen.
        assertAt(20.0, 120.0, still, still.spot(20.0, 120.0))
    }
}
