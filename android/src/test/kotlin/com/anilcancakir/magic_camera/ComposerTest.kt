package com.anilcancakir.magic_camera

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** The same pictures and cases as tool/make_picture_fixtures.py, which is the reference. */
class ComposerTest {
    private fun picture(name: String): Pixels {
        val bytes = File("../test/fixtures/pictures/$name.ppm").readBytes()
        // Three lines: the format, the size, and the largest value.
        var at = 0
        val header =
            List(3) {
                val start = at
                while (bytes[at] != '\n'.code.toByte()) at++
                String(bytes, start, at++ - start)
            }
        assertEquals("P6", header[0])
        val (width, height) = header[1].split(" ").map(String::toInt)

        fun channel(i: Int) = bytes[at + i].toInt() and 0xFF

        return Pixels(
            width,
            height,
            IntArray(width * height) {
                0xFF shl 24 or (channel(3 * it) shl 16) or (channel(3 * it + 1) shl 8) or channel(3 * it + 2)
            },
        )
    }

    private fun check(
        name: String,
        area: Box,
        turns: Int,
        isMirrored: Boolean,
        compose: (Pixels) -> Pixels,
    ) {
        val source = picture("source")
        val rect = bufferRect(area, turns, isMirrored, source.width, source.height)
        val part =
            Pixels(
                rect.width,
                rect.height,
                IntArray(rect.width * rect.height) {
                    val row = rect.top + it / rect.width
                    source.colours[row * source.width + rect.left + it % rect.width]
                },
            )

        val made = compose(part)

        val wanted = picture(name)
        assertEquals(wanted.width to wanted.height, made.width to made.height)
        assertArrayEquals(wanted.colours, made.colours)
    }

    @Test
    fun `a cut-out of a turned buffer`() =
        check("cut_out", Box(0.1, 0.2, 0.8, 0.9), turns = 1, isMirrored = false) {
            compose(it, 1, false, 50, 93)
        }

    @Test
    fun `a cut-out of a mirrored buffer`() =
        check("cut_out_mirrored", Box(0.0, 0.0, 0.55, 0.5), turns = 0, isMirrored = true) {
            compose(it, 0, true, 88, 60)
        }

    @Test
    fun `a region with a strip, outlines and plates`() =
        check("region", Box.WHOLE, turns = 2, isMirrored = false) {
            compose(
                it,
                2,
                false,
                100,
                75,
                pad = 18,
                line = 1,
                outlines = intArrayOf(10, 30, 40, 60, 60, 22, 96, 50),
                plates = intArrayOf(10, 64, 2, 1, 0, 0, 2, 12),
            )
        }

    @Test
    fun `a region of a turned and mirrored buffer`() =
        check("region_turned", Box(0.25, 0.125, 0.875, 0.75), turns = 3, isMirrored = true) {
            compose(
                it,
                3,
                true,
                60,
                80,
                line = 2,
                outlines = intArrayOf(12, 20, 40, 55),
                plates = intArrayOf(2, 66, 1, 3045),
            )
        }
}
