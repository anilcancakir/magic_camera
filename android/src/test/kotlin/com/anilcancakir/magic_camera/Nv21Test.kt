package com.anilcancakir.magic_camera

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer

class Nv21Test {
    /** Rows of [samples] in a buffer with gaps, whose last row ends with its last sample as Android's does. */
    private fun plane(
        samples: List<List<Int>>,
        rowStride: Int,
        pixelStride: Int,
    ): Plane {
        val size = (samples.size - 1) * rowStride + (samples[0].size - 1) * pixelStride + 1
        val buffer = ByteBuffer.allocateDirect(size)
        samples.forEachIndexed { y, row ->
            row.forEachIndexed { x, value -> buffer.put(y * rowStride + x * pixelStride, value.toByte()) }
        }

        return Plane(buffer, rowStride, pixelStride)
    }

    private fun rows(
        width: Int,
        height: Int,
        value: (Int, Int) -> Int,
    ) = List(height) { y -> List(width) { x -> value(x, y) } }

    /** 4 by 2 pixels: brightness 0, 10, 20 ... and one colour for each half. */
    private val small =
        Nv21(4, 2, byteArrayOf(0, 10, 20, 30, 40, 50, 60, 70, 128.toByte(), 128.toByte(), 228.toByte(), 128.toByte()))

    private fun reds(pixels: Pixels) = pixels.colours.map { it shr 16 and 0xFF }

    @Test
    fun `a part of a frame is copied from every layout of its planes`() {
        val luma = plane(rows(8, 6) { x, y -> 10 * y + x }, rowStride = 11, pixelStride = 1)
        for (pixelStride in 1..2) {
            val u = plane(rows(4, 3) { x, y -> 100 + 10 * y + x }, rowStride = 12, pixelStride)
            val v = plane(rows(4, 3) { x, y -> 200 + 10 * y + x }, rowStride = 12, pixelStride)

            // The odd edges move to even ones.
            val copy = Nv21.copyOf(PixelBox(3, 2, 5, 4), luma, u, v, ::ByteArray)

            assertEquals(6 to 4, copy.width to copy.height)
            val wanted =
                listOf(22, 23, 24, 25, 26, 27, 32, 33, 34, 35, 36, 37, 42, 43, 44, 45, 46, 47, 52, 53, 54, 55, 56, 57) +
                    listOf(211, 111, 212, 112, 213, 113, 221, 121, 222, 122, 223, 123)
            assertEquals(wanted, copy.bytes.map { it.toInt() and 0xFF })
            assertEquals(0, u.buffer.position())
        }
    }

    @Test
    fun `a frame becomes upright with every turn`() {
        val left = 0..3
        val grey = Nv21(4, 2, small.bytes.copyOf().also { it[10] = 128.toByte() })

        assertEquals(left.map { it * 10 } + left.map { 40 + it * 10 }, reds(grey.upright(0, 4)))
        val once = grey.upright(1, 4)
        assertEquals(2 to 4, once.width to once.height)
        assertEquals(listOf(40, 0, 50, 10, 60, 20, 70, 30), reds(once))
        assertEquals(listOf(70, 60, 50, 40, 30, 20, 10, 0), reds(grey.upright(2, 4)))
        assertEquals(listOf(30, 70, 20, 60, 10, 50, 0, 40), reds(grey.upright(3, 4)))
    }

    @Test
    fun `a frame shrinks to means and keeps its colours`() {
        val pixels = small.upright(0, 2)

        assertEquals(2 to 1, pixels.width to pixels.height)
        // Grey 25 at the left, and 45 with much red at the right.
        val grey = 0xFF shl 24 or (25 shl 16) or (25 shl 8) or 25
        val red = 0xFF shl 24 or (185 shl 16) or (0 shl 8) or 45
        assertArrayEquals(intArrayOf(grey, red), pixels.colours)
    }

    /** A PGM of any size, as `make_signal_fixtures.py` writes them. */
    private class Page(
        val width: Int,
        val height: Int,
        val bytes: ByteArray,
    )

    private fun page(name: String): Page {
        val all = File("../test/fixtures/signals/$name.pgm").readBytes()
        val ends = all.indices.filter { all[it] == '\n'.code.toByte() }
        val (width, height) = String(all.copyOfRange(ends[0] + 1, ends[1])).split(" ").map(String::toInt)

        return Page(width, height, all.copyOfRange(ends[2] + 1, all.size))
    }

    /** A frame of [page] repeated, which lies turned in the buffer so that [turns] make it upright again. */
    private fun frameOf(
        page: Page,
        width: Int,
        height: Int,
        turns: Int = 0,
    ): Nv21 {
        val isOnItsSide = turns % 2 == 1
        val across = if (isOnItsSide) height else width
        val down = if (isOnItsSide) width else height
        val bytes = ByteArray(Nv21.sizeOf(across, down))
        for (y in 0 until height) {
            for (x in 0 until width) {
                val (sensorX, sensorY) =
                    when (turns) {
                        1 -> y to width - 1 - x
                        2 -> width - 1 - x to height - 1 - y
                        3 -> height - 1 - y to x
                        else -> x to y
                    }
                bytes[sensorY * across + sensorX] = page.bytes[(y % page.height) * page.width + x % page.width]
            }
        }

        return Nv21(across, down, bytes)
    }

    private fun boxOf(
        frameWidth: Int,
        frameHeight: Int,
        left: Int,
        top: Int,
        width: Int,
        height: Int,
    ) = Box(
        left.toDouble() / frameWidth,
        top.toDouble() / frameHeight,
        (left + width).toDouble() / frameWidth,
        (top + height).toDouble() / frameHeight,
    )

    @Test
    fun `the detail of a box is that of OpenCV`() {
        val cases = File("../test/fixtures/signals/detail.txt").readLines().filterNot { it.startsWith("#") }
        assertEquals(8, cases.size)
        for (line in cases) {
            val fields = line.split(" ")
            val numbers = fields.subList(2, 8).map(String::toInt)
            val (frameWidth, frameHeight) = numbers
            val frame = frameOf(page(fields[1]), frameWidth, frameHeight)
            val expected = fields[8].toDouble()
            val box = boxOf(frameWidth, frameHeight, numbers[2], numbers[3], numbers[4], numbers[5])

            val found = frame.boxSharpness(box, turns = 0)

            assertEquals(fields[0], expected, found, 0.01 * expected)
        }
    }

    @Test
    fun `the detail of a box does not depend on the turn`() {
        val page = page("text")
        val box = boxOf(192, 128, 6, 10, 90, 62)
        val upright = frameOf(page, 192, 128).boxSharpness(box, turns = 0)

        for (turns in 1..3) {
            assertEquals("turns $turns", upright, frameOf(page, 192, 128, turns).boxSharpness(box, turns), 0.0)
        }
    }

    @Test
    fun `a box beyond the edge has the detail of what is on the frame`() {
        val frame = frameOf(page("text"), 192, 128)
        val inside = frame.boxSharpness(Box(0.5, 0.0, 1.0, 1.0), turns = 0)

        assertTrue(inside > 1000)
        assertEquals(inside, frame.boxSharpness(Box(0.5, -0.5, 1.5, 1.0), turns = 0), 0.0)
    }

    @Test
    fun `a flat box and one of one pixel have no detail`() {
        val frame = Nv21(100, 100, ByteArray(Nv21.sizeOf(100, 100)) { 90 })

        assertEquals(0.0, frame.boxSharpness(Box(0.0, 0.0, 1.0, 1.0), turns = 0), 0.0)
        assertEquals(0.0, frame.boxSharpness(Box(0.5, 0.5, 0.51, 0.51), turns = 0), 0.0)
    }
}
