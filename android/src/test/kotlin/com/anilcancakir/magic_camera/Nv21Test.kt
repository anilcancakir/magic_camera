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

    @Test
    fun `the sharpness of a box is that of its part alone`() {
        fun fixture(name: String): ByteArray {
            val bytes = File("../test/fixtures/signals/$name.pgm").readBytes()

            return bytes.copyOfRange("P5\n160 120\n255\n".length, bytes.size)
        }
        // The sharp picture above the blurred one.
        val frame = Nv21(160, 240, fixture("sharp") + fixture("blurred") + ByteArray(160 * 120) { 128.toByte() })

        assertEquals(0.806, frame.boxSharpness(Box(0.0, 0.0, 1.0, 0.5), turns = 0), 0.005)
        assertEquals(0.302, frame.boxSharpness(Box(0.0, 0.5, 1.0, 1.0), turns = 0), 0.005)
        // Turned clockwise, the lower half is the left one.
        assertEquals(0.302, frame.boxSharpness(Box(0.0, 0.0, 0.5, 1.0), turns = 1), 0.005)
        assertEquals(0.806, frame.boxSharpness(Box(0.5, 0.0, 1.0, 1.0), turns = 1), 0.005)
    }

    @Test
    fun `a box beyond the edge has the sharpness of what is on the frame`() {
        // Dots that a blur takes away.
        val frame = Nv21(32, 32, ByteArray(Nv21.sizeOf(32, 32)) { if ((it + it / 32) % 2 == 0) 0 else 100 })
        val inside = frame.boxSharpness(Box(0.5, 0.0, 1.0, 1.0), turns = 0)

        assertTrue(inside > 0.8)
        assertEquals(inside, frame.boxSharpness(Box(0.5, -0.5, 1.5, 1.0), turns = 0), 0.0)
    }
}
