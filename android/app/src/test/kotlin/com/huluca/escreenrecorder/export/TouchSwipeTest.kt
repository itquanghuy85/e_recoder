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

    /** The spot as Android draws it: see-through white with a grey rim. */
    private fun IntArray.spot(cx: Double, cy: Double) = apply {
        for (y in 0 until h) for (x in 0 until w) {
            if (hypot(x - cx, y - cy) > 5) continue
            // Smooth edges, as in a real picture made smaller.
            var sum = 0.0
            for (sy in 0..3) for (sx in 0..3) {
                val r = hypot(x + sx / 4.0 - 0.375 - cx, y + sy / 4.0 - 0.375 - cy)
                val (a, l) = if (r <= 2.6) 0.65 to 255 else if (r <= 3.4) 0.4 to 175 else 0.0 to 0
                sum += this[y * w + x] * (1 - a) + l * a
            }
            this[y * w + x] = (sum / 16).toInt()
        }
    }

    /** The spot of One UI on a Z Fold8 (26/12): an even see-through white disc, a thin and almost solid blue rim. */
    private fun IntArray.oneUiSpot(cx: Double, cy: Double) = apply {
        for (y in 0 until h) for (x in 0 until w) {
            if (hypot(x - cx, y - cy) > 4) continue
            var sum = 0.0
            for (sy in 0..7) for (sx in 0..7) {
                val r = hypot(x + sx / 8.0 - 0.4375 - cx, y + sy / 8.0 - 0.4375 - cy)
                val (a, l) = if (r <= 2.35) 0.595 to 255 else if (r <= 2.65) 0.93 to 200 else 0.0 to 0
                sum += this[y * w + x] * (1 - a) + l * a
            }
            this[y * w + x] = (sum / 64).toInt()
        }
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

    @Test
    fun `a drag that goes on over a page that came in at once is a swipe`() = assertSwipe(
        // Seen on an A55: the finger landed 58 ms before a new page replaced the old one, and pulled down.
        film { ms ->
            picture(if (ms < 1100) list else other).also { if (ms in 1040..1500) it.spot(70.0, 150.0 + moved(ms, 1100, 4.0)) }
        },
    )

    @Test
    fun `a finger that moves from its very first frame over a still page is a swipe`() {
        // Seen on a CPH2237 (26/12): the first picture of the dot was passed over because the dot had moved in
        // the next one, and the picture before the second already had the dot in it.
        val ys = listOf(142.8, 140.2, 138.7, 137.5, 136.1, 133.4, 132.2, 129.8, 128.4, 127.2, 124.6, 123.1, 121.9, 119.3, 117.8, 115.4, 112.8, 110.2, 107.5, 105.1)
        val frames = (0L..3000L step 17).map { ms ->
            val i = ((ms - 1003) / 17).toInt()
            LumaDecoder.Frame(ms, picture(still).also { if (ms in 1003..1400) it.spot(54.2, ys[minOf(i, ys.size - 1)]) }, w, h)
        }
        assertSwipe(frames)
    }

    // ---- the dot of newer Samsung phones ----

    @Test
    fun `a Samsung dot on a white card is a tap, in its place`() {
        val frames = film { ms -> IntArray(w * h) { 254 }.also { if (ms in 1040..1140) it.oneUiSpot(57.0, 99.3) } }
        assertTap(frames)
        val r = locate(frames).first()
        assertEquals(57.5 / w, r["x"] as Double, 0.01)
        assertEquals(99.8 / h, r["y"] as Double, 0.01)
    }

    @Test
    fun `a Samsung dot on text and on a dark button is a tap`() {
        assertTap(film { ms -> picture(list).also { if (ms in 1040..1140) it.oneUiSpot(57.0, 99.3) } })
        assertTap(film { ms -> IntArray(w * h) { 85 }.also { if (ms in 1040..1140) it.oneUiSpot(57.0, 99.3) } })
    }

    @Test
    fun `a Samsung dot carried away over white is a swipe`() = assertSwipe(
        film { ms -> IntArray(w * h) { 254 }.also { if (ms in 1040..1500) it.oneUiSpot(57.0, 160.0 - moved(ms, 1100, 4.0)) } },
    )

    @Test
    fun `a keyboard that slides away while the dot stands still is a tap`() = assertTap(
        (0L..3000L step 11).map { ms ->
            val s = if (ms < 1090) 0 else minOf(90, ((ms - 1090) / 11 + 1).toInt() * 3)
            val pic = picture { x, y -> if (y < 110) still(x, y) else if (y < 110 + s) 235 else list(x, y - s) }
            LumaDecoder.Frame(ms, pic.also { if (ms in 1003..1130) it.oneUiSpot(54.0, 80.0) }, w, h)
        },
    )

    // ---- things that look like the dot ----

    @Test
    fun `a dot that shows in the very step the page starts to move is not a finger`() {
        // Seen on a Z Fold8: "More" opens a sheet over the bottom bar and the lit "Home" tab fades like a dot.
        val frames = (0L..3000L step 17).map { ms ->
            val moved = if (ms < 1003) 0 else ((ms - 1003) / 17).toInt() * 30
            val rows = picture(list)
            val sheet = picture(other)
            val a = IntArray(w * h) { if (it / w >= h - moved) sheet[it] else rows[it] }
            LumaDecoder.Frame(ms, a.also { if (ms in 1003..1015) it.spot(30.0, 60.0) }, w, h)
        }
        assertTrue(locate(frames).first()["via"] != "dot")
    }

    private fun found(via: String, loose: Boolean = false) = mapOf<String, Any?>("tMs" to 1L, "via" to via, "loose" to loose)

    @Test
    fun `a few dots among many touches are not dots`() {
        val r = TouchScan.trusted(List(10) { found(if (it < 3) "dot" else "none") })
        assertEquals(0, r.count { it["via"] == "dot" })
        val ok = TouchScan.trusted(List(10) { found(if (it < 7) "dot" else "none") })
        assertEquals(7, ok.count { it["via"] == "dot" })
    }

    @Test
    fun `the loose patch counts only on a phone that draws its dot in another way`() {
        val mixed = TouchScan.trusted(List(10) { found("dot", loose = it > 6) })
        assertEquals(7, mixed.count { it["via"] == "dot" })
        val own = TouchScan.trusted(List(10) { found(if (it < 8) "dot" else "react", loose = true) })
        assertEquals(8, own.count { it["via"] == "dot" })
    }

    // ---- a video whose touches were not heard ----

    @Test
    fun `every dot of a whole recording is found once, a short tap too`() {
        val frames = film { ms ->
            picture(if (ms < 1600) list else other).also {
                if (ms in 1000..1120) it.spot(70.0, 150.0)
                if (ms in 2500..2570) it.spot(30.0, 60.0)
            }
        }
        val seen = TouchScan.dotTouches(TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }, 4000).map { it.toMap() }
        assertEquals(2, seen.size)
        assertEquals(1000.0, (seen[0]["tMs"] as Long).toDouble(), 40.0)
        assertEquals(70.5 / w, seen[0]["x"] as Double, 0.02)
        assertEquals(2500.0, (seen[1]["tMs"] as Long).toDouble(), 40.0)
        assertEquals(60.5 / h, seen[1]["y"] as Double, 0.02)
    }

    @Test
    fun `where a swipe comes to rest is not another touch`() {
        // Seen on an A55: a fast flick over a page that does not move; the dot rested, then faded.
        val frames = film { ms ->
            picture(list).also { if (ms in 1000..1700) it.spot(40.0 + moved(ms, 1130, 9.0, 45.0), 190.0 - moved(ms, 1130, 16.0, 80.0)) }
        }
        val seen = TouchScan.dotTouches(TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }, 4000).map { it.toMap() }
        assertEquals(listOf(1000.0), seen.map { Math.round((it["tMs"] as Long) / 50.0) * 50.0 })
    }

    @Test
    fun `a recording without dots gives no touches`() {
        val frames = film { ms -> picture(if (ms < 1600) list else other) }
        assertEquals(0, TouchScan.dotTouches(TouchScan.WindowSource { a, b -> frames.filter { it.ms in a..b } }, 4000).size)
    }

    // ---- taps that must stay taps ----

    @Test
    fun `a dot that stays put while a new page comes in at once is a tap`() = assertTap(
        film { ms ->
            picture(if (ms < 1100) list else other).also { if (ms in 1040..1400) it.spot(70.0, 150.0) }
        },
    )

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
