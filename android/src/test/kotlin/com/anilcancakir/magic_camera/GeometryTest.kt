package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GeometryTest {
    /** A quarter of the way in from the left, at the very top. */
    private val corner = Box(left = 0.25, top = 0.0, right = 0.5, bottom = 0.25)

    private fun assertBox(
        expected: Box,
        actual: Box,
    ) {
        assertEquals(expected.left, actual.left, 1e-9)
        assertEquals(expected.top, actual.top, 1e-9)
        assertEquals(expected.right, actual.right, 1e-9)
        assertEquals(expected.bottom, actual.bottom, 1e-9)
    }

    @Test
    fun `a clockwise turn takes the top left corner to the top right`() =
        assertEquals(Spot(1.0, 0.0), Spot(0.0, 0.0).turned(1))

    @Test
    fun `a turned box stays a box with its corners in order`() {
        assertBox(Box(0.75, 0.25, 1.0, 0.5), corner.turned(1))
        assertBox(Box(0.5, 0.75, 0.75, 1.0), corner.turned(2))
        assertBox(Box(0.0, 0.5, 0.25, 0.75), corner.turned(3))
    }

    @Test
    fun `turning back undoes a turn`() {
        for (turns in 0..3) assertBox(corner, corner.turned(turns).turned(-turns))
    }

    @Test
    fun `bounds are measured from the upright picture`() =
        assertBox(Box(0.5, 0.25, 0.75, 0.5), Box.ofPixels(540, 360, 810, 720, width = 1080, height = 1440))

    @Test
    fun `a place in the crop is a place in the whole and back`() {
        val crop = Box(0.0, 0.125, 1.0, 0.875)

        assertBox(Box(0.25, 0.125, 0.5, 0.3125), corner.within(crop))
        assertBox(corner, corner.within(crop).relativeTo(crop))
    }

    @Test
    fun `a crop past the edge ends at the edge`() =
        assertEquals(Box(0.0, 0.0, 1.0, 0.5), Box(-0.1, -0.2, 1.3, 0.5).clamped())

    @Test
    fun `a crop becomes whole pixels inside the picture`() {
        assertEquals(PixelBox(1, 0, 2, 4), Box(0.3, 0.0, 0.7, 1.0).toPixels(4, 4))
        assertEquals(PixelBox(3, 3, 1, 1), Box(1.0, 1.0, 1.0, 1.0).toPixels(4, 4))
    }

    @Test
    fun `the display's turn is undone`() {
        assertEquals(listOf(0, 3, 2, 1), (0..3).map(::turnsAgainstDisplay))
    }

    @Test
    fun `a frame straight from the sensor needs the sensor's turn`() {
        val placed =
            Placement.of(
                width = 1440,
                height = 1080,
                crop = Box.WHOLE,
                rotationDegrees = 90,
                isTurnedByCamera = false,
                display = 0,
                isMirrored = false,
            )

        assertEquals(Placement(1080, 1440, quarterTurns = 1, bufferTurns = 1, isMirrored = false, Box.WHOLE), placed)
    }

    @Test
    fun `a frame the camera turned needs the display's turn only`() {
        val placed =
            Placement.of(
                width = 1440,
                height = 1080,
                crop = Box.WHOLE,
                rotationDegrees = 0,
                isTurnedByCamera = true,
                display = 1,
                isMirrored = true,
            )

        assertEquals(Placement(1440, 1080, quarterTurns = 3, bufferTurns = 0, isMirrored = true, Box.WHOLE), placed)
    }

    @Test
    fun `decoding skips pixels only while enough are left`() {
        assertEquals(1, sampleSize(longestSide = 4000, maxSide = null))
        assertEquals(1, sampleSize(longestSide = 4000, maxSide = 2001))
        assertEquals(2, sampleSize(longestSide = 4000, maxSide = 2000))
        assertEquals(4, sampleSize(longestSide = 4000, maxSide = 640))
    }

    @Test
    fun `a centre outside the picture is seen as outside`() {
        assertTrue(Box(-0.1, 0.0, 0.3, 0.2).hasCentreInside)
        assertFalse(Box(-0.4, 0.0, 0.1, 0.2).hasCentreInside)
    }
}
