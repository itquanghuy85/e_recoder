package com.huluca.escreenrecorder.export

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream

/**
 * The GIF writer had no test (audit 22/12 build #3). The file is decoded here by a plain GIF89a reader
 * (as any viewer would) and every pixel compared, including a frame long enough to fill the LZW table
 * and start it again, where code-size mistakes show.
 */
class GifWriterTest {
    private fun decode(gif: ByteArray): Triple<Int, Int, List<ByteArray>> {
        var i = 0
        fun u8() = gif[i++].toInt() and 0xFF
        fun u16() = u8() or (u8() shl 8)
        assertEquals("GIF89a", String(gif, 0, 6)); i = 6
        val w = u16(); val h = u16()
        val flags = u8(); u8(); u8()
        if (flags and 0x80 != 0) i += 3 * (1 shl ((flags and 7) + 1))
        val frames = mutableListOf<ByteArray>()
        while (true) {
            when (u8()) {
                0x21 -> { u8(); while (true) { val n = u8(); if (n == 0) break; i += n } }
                0x2C -> {
                    i += 8; val f = u8(); if (f and 0x80 != 0) i += 3 * (1 shl ((f and 7) + 1))
                    val min = u8()
                    val data = ByteArrayOutputStream()
                    while (true) { val n = u8(); if (n == 0) break; data.write(gif, i, n); i += n }
                    frames += lzw(data.toByteArray(), min, w * h)
                }
                0x3B -> return Triple(w, h, frames)
                else -> error("bad block at $i")
            }
        }
    }

    private fun lzw(data: ByteArray, min: Int, size: Int): ByteArray {
        val clear = 1 shl min; val eoi = clear + 1
        val dict = ArrayList<ByteArray>()
        fun reset() { dict.clear(); for (c in 0 until clear) dict += byteArrayOf(c.toByte()); dict += ByteArray(0); dict += ByteArray(0) }
        reset()
        var codeSize = min + 1
        var bit = 0
        val out = ByteArrayOutputStream()
        var prev: ByteArray? = null
        while (true) {
            var code = 0
            for (b in 0 until codeSize) {
                val byte = data[(bit + b) / 8].toInt() and 0xFF
                code = code or (((byte shr ((bit + b) % 8)) and 1) shl b)
            }
            bit += codeSize
            if (code == clear) { reset(); codeSize = min + 1; prev = null; continue }
            if (code == eoi) break
            val entry = when {
                code < dict.size -> dict[code]
                code == dict.size && prev != null -> prev + prev[0]
                else -> error("bad code $code (table ${dict.size})")
            }
            out.write(entry)
            if (prev != null && dict.size < 4096) dict += prev + entry[0]
            prev = entry
            if (dict.size == (1 shl codeSize) && codeSize < 12) codeSize++
        }
        val r = out.toByteArray()
        assertEquals(size, r.size)
        return r
    }

    private fun write(w: Int, h: Int, frames: List<ByteArray>): ByteArray {
        val bytes = ByteArrayOutputStream()
        val g = GifWriter(bytes, w, h, IntArray(256) { it * 0x010101 })
        for (f in frames) g.addFrame(f, 10)
        g.finish()
        return bytes.toByteArray()
    }

    @Test fun smallFramesRoundTrip() {
        val a = ByteArray(16) { (it % 3).toByte() }
        val b = ByteArray(16) { 7 }
        val (w, h, frames) = decode(write(4, 4, listOf(a, b)))
        assertEquals(4, w); assertEquals(4, h)
        assertEquals(2, frames.size)
        assertArrayEquals(a, frames[0])
        assertArrayEquals(b, frames[1])
    }

    @Test fun aLongFrameFillsTheTableAndStillRoundTrips() {
        // Pseudo-random over all 256 indices: many distinct strings, so the 4096-code table fills up
        // several times and is cleared.
        var x = 12345
        val px = ByteArray(320 * 240) { x = x * 1103515245 + 12345; ((x ushr 16) and 0xFF).toByte() }
        val (_, _, frames) = decode(write(320, 240, listOf(px)))
        assertArrayEquals(px, frames.single())
    }

    @Test fun thePaletteGivesBackTheColoursItWasBuiltFrom() {
        val red = 0xFFF80000.toInt(); val green = 0xFF00F800.toInt(); val blue = 0xFF0000F8.toInt()
        val p = Palette(listOf(IntArray(30) { listOf(red, green, blue)[it % 3] }))
        // Colours are kept at 5 bits a channel and spread back to 8: within one 5-bit step (8).
        for (c in listOf(red, green, blue)) {
            val got = p.colors[p.index(c)]
            for (sh in listOf(16, 8, 0)) {
                val d = kotlin.math.abs(((got shr sh) and 0xFF) - ((c shr sh) and 0xFF))
                assertTrue("channel $sh of ${Integer.toHexString(c)}: ${Integer.toHexString(got)}", d <= 8)
            }
        }
    }
}
