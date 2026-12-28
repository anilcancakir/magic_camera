package com.anilcancakir.magic_camera

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** The same pictures and numbers as test/darwin/signals/main.swift. */
class SignalsTest {
    private fun picture(name: String): Grey {
        val bytes = File("../test/fixtures/signals/$name.pgm").readBytes()
        val header = "P5\n160 120\n255\n".length

        return Grey(160, 120, IntArray(160 * 120) { bytes[header + it].toInt() and 0xFF })
    }

    private fun motion(
        from: String,
        to: String,
    ) = motionBetween(pyramidOf(picture(from)), pyramidOf(picture(to)))

    @Test
    fun `brightness and sharpness tell the pictures apart`() {
        assertEquals(0.5021, brightnessOf(picture("sharp")), 0.002)
        assertEquals(0.806, sharpnessOf(picture("sharp")), 0.005)
        assertEquals(0.302, sharpnessOf(picture("blurred")), 0.005)
        assertEquals(0.0157, brightnessOf(picture("covered")), 0.002)
    }

    @Test
    fun `a flat picture has no sharpness`() {
        assertEquals(0.0, sharpnessOf(Grey(16, 16, IntArray(256) { 90 })), 0.0)
    }

    @Test
    fun `a moved picture`() {
        val motion = motion("sharp", "moved")

        assertEquals(0.05, motion.sideways, 0.004)
        assertEquals(4.0 / 120, motion.up, 0.004)
        assertEquals(1.0, motion.scale, 0.005)
        assertEquals(0.71, motion.confidence, 0.05)
    }

    @Test
    fun `a grown picture`() {
        val motion = motion("sharp", "scaled")

        assertEquals(1.06, motion.scale, 0.01)
        assertEquals(0.0, motion.sideways, 0.004)
        assertEquals(0.0, motion.up, 0.005)
    }

    @Test
    fun `a moved and shrunk picture`() {
        val motion = motion("sharp", "shrunk")

        assertEquals(0.95, motion.scale, 0.01)
        assertEquals(-6.0 / 160, motion.sideways, 0.004)
        assertEquals(-3.0 / 120, motion.up, 0.005)
    }

    @Test
    fun `nothing to follow on a covered lens`() {
        assertEquals(Motion.NONE, motion("covered", "covered"))
        assertEquals(Motion.NONE, motion("sharp", "covered"))
    }

    @Test
    fun `a picture becomes grey at the wanted side`() {
        val grey = greyOf(640, 480, 160) { x, _ -> if (x < 320) 0 else 200 }

        assertEquals(160, grey.width)
        assertEquals(120, grey.height)
        assertEquals(0, grey[79, 0])
        assertEquals(200, grey[80, 119])
    }

    @Test
    fun `gravity in the axes of the picture`() {
        val down = doubleArrayOf(0.0, 1.0, 0.0)
        // Upright, then on its side with the right edge up, then flat with the screen up.
        assertArrayEquals(down, pictureGravity(0.0, -9.8, 0.0, 0, false)!!, 1e-9)
        assertArrayEquals(down, pictureGravity(-9.8, 0.0, 0.0, 1, false)!!, 1e-9)
        assertArrayEquals(down, pictureGravity(0.0, -9.8, 0.0, 0, true)!!, 1e-9)
        assertArrayEquals(doubleArrayOf(0.0, 0.0, 1.0), pictureGravity(0.0, 0.0, -9.8, 0, false)!!, 1e-9)
        assertArrayEquals(doubleArrayOf(0.0, 0.0, -1.0), pictureGravity(0.0, 0.0, -9.8, 0, true)!!, 1e-9)
        assertArrayEquals(doubleArrayOf(1.0, 0.0, 0.0), pictureGravity(9.8, 0.0, 0.0, 0, false)!!, 1e-9)
        assertArrayEquals(doubleArrayOf(-1.0, 0.0, 0.0), pictureGravity(9.8, 0.0, 0.0, 0, true)!!, 1e-9)
        assertNull(pictureGravity(0.0, 0.0, 0.0, 0, false))
    }

    @Test
    fun `the lens angle across the picture`() {
        assertEquals(60.0, angleAcross(60.0, 1.0, 1920, 1080), 1e-9)
        assertEquals(46.8264, angleAcross(60.0, 1.0, 1440, 1920), 1e-3)
        assertEquals(32.2042, angleAcross(60.0, 2.0, 1920, 1080), 1e-3)
    }
}
