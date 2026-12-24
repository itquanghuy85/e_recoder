package com.huluca.escreenrecorder.export

import kotlin.math.hypot
import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Clean recording + automatic marks: a swipe is not a press, also when "show taps" drew its dot. The
 * finger lands at 1000 ms (its dot shows from 1040); every case says what the picture does after that.
 */
class TouchSwipeTest {
    private val w = TouchScan.W
    private val h = TouchScan.H

    /** A page of text-like rows, taller and wider than the screen: no two rows alike. */
    private fun page(seed: Int): (Int, Int) -> Int {
        val r = Random(seed)
        val pw = w * 3
        val ph = h * 3
        val a = IntArray(pw * ph) { 235 }
        var y = 4
        while (y < ph - 8) {
            var x = 4
            while (x < pw - 12) {
                val len = 3 + r.nextInt(8)
                val ink = 30 + r.nextInt(90)
                for (yy in y until y + 4) for (xx in x until minOf(pw, x + len)) a[yy * pw + xx] = ink
                x += len + 2 + r.nextInt(5)
            }
            y += 8 + r.nextInt(8)
        }
        return { px, py -> a[(py + h).coerceIn(0, ph - 1) * pw + (px + w).coerceIn(0, pw - 1)] }
    }

    private val list = page(1)
    private val other = page(2)
    private val still: (Int, Int) -> Int = { _, _ -> 235 }

    private fun IntArray.disc(cx: Double, cy: Double, r: Double = 4.5, luma: Int = 130) = apply {
        for (y in 0 until h) for (x in 0 until w) if (hypot(x - cx, y - cy) <= r) this[y * w + x] = luma
    }

    private fun film(draw: (Long) -> IntArray) = (0L..4000L step 33).map { LumaDecoder.Frame(it, draw(it), w, h) }

    private fun picture(p: (Int, Int) -> Int) = IntArray(w * h) { p(it % w, it / w) }

    /** Pixels moved [speed] px a frame from [from] on, at most [max]. */
    private fun moved(ms: Long, from: Long, speed: Double, max: Double = 90.0) =
        if (ms < from) 0.0 else minOf(max, ((ms - from) / 33 + 1) * speed)

    private fun locate(frames: List<LumaDecoder.Frame>, times: List<Long> = listOf(1000L)) =
        TouchScan.locateWith(TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }, times, dots = true)

    private fun assertSwipe(frames: List<LumaDecoder.Frame>) {
        val r = locate(frames).first()
        assertEquals("dot", r["via"])
        assertTrue("dist ${r["dist"]}", (r["dist"] as Double) >= 0.05)
    }

    private fun assertTap(frames: List<LumaDecoder.Frame>, times: List<Long> = listOf(1000L)) {
        val r = locate(frames, times).first()
        assertEquals("dot", r["via"])
        assertEquals(0.0, r["dist"] as Double, 0.0)
    }

    // ---- swipes ----

    @Test
    fun `a slow drag where nothing scrolls is a swipe`() = assertSwipe(
        film { ms -> picture(still).also { if (ms in 1040..1700) it.disc(54.0, 160.0 - moved(ms, 1140, 3.0)) } },
    )

    @Test
    fun `a list that starts to scroll late, under the finger, is a swipe`() = assertSwipe(
        film { ms ->
            val s = moved(ms, 1200, 4.0)
            picture { x, y -> list(x, y + s.toInt()) }.also { if (ms in 1040..1800) it.disc(54.0, 160.0 - s - if (s > 0) 2 else 0) }
        },
    )

    @Test
    fun `a page dragged sideways is a swipe`() = assertSwipe(
        film { ms ->
            val s = moved(ms, 1200, 5.0)
            picture { x, y -> list(x + s.toInt(), y) }.also { if (ms in 1040..1700) it.disc(85.0 - s - if (s > 0) 2 else 0, 120.0) }
        },
    )

    @Test
    fun `a list under a fixed header is a swipe`() = assertSwipe(
        film { ms ->
            val s = moved(ms, 1200, 4.0)
            picture { x, y -> if (y < 40) other(x, y) else list(x, y + s.toInt()) }
                .also { if (ms in 1040..1800) it.disc(54.0, 170.0 - s - if (s > 0) 2 else 0) }
        },
    )

    // ---- taps that must stay taps ----

    @Test
    fun `a finger that trembles two pixels is a tap`() = assertTap(
        film { ms -> picture(still).also { if (ms in 1040..1500) it.disc(54.0 + (ms / 33) % 3, 160.0) } },
    )

    @Test
    fun `a digit appearing elsewhere after the dot fades is a tap`() = assertTap(
        film { ms ->
            picture(still).also {
                if (ms in 1040..1200) it.disc(54.0, 180.0)
                if (ms >= 1230) it.disc(90.0, 60.0, r = 3.5)
            }
        },
    )

    @Test
    fun `a key highlight off the finger that outlasts the dot is a tap`() = assertTap(
        film { ms ->
            picture(still).also {
                if (ms in 1040..1400) it.disc(58.0, 184.0, r = 6.0, luma = 190)
                if (ms in 1040..1200) it.disc(54.0, 180.0)
            }
        },
    )

    @Test
    fun `a second tap elsewhere does not make the first one a swipe`() = assertTap(
        film { ms ->
            picture(still).also {
                if (ms in 1040..1200) it.disc(54.0, 180.0)
                if (ms in 1390..1500) it.disc(30.0, 100.0)
            }
        },
        listOf(1000L, 1350L),
    )

    @Test
    fun `a page sliding away after the dot faded is a tap`() = assertTap(
        film { ms ->
            val s = moved(ms, 1260, 8.0)
            picture { x, y -> list(x + s.toInt(), y) }.also { if (ms in 1040..1220) it.disc(54.0, 160.0) }
        },
    )

    @Test
    fun `a page sliding while the dot still sits where it landed is a tap`() = assertTap(
        film { ms ->
            val s = moved(ms, 1200, 6.0)
            picture { x, y -> list(x + s.toInt(), y) }.also { if (ms in 1040..1600) it.disc(54.0, 160.0) }
        },
    )

    @Test
    fun `a keyboard pushing the page up is a tap`() = assertTap(
        film { ms ->
            val s = moved(ms, 1260, 9.0)
            picture { x, y -> if (y > h - s) other(x, y) else list(x, y + s.toInt()) }
                .also { if (ms in 1040..1220) it.disc(54.0, 200.0) }
        },
    )
}
