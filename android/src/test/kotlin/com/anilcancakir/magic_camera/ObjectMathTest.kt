package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ObjectMathTest {
    private fun assertBox(
        expected: Box,
        box: Box,
    ) {
        assertEquals(expected.left, box.left, 1e-6)
        assertEquals(expected.top, box.top, 1e-6)
        assertEquals(expected.right, box.right, 1e-6)
        assertEquals(expected.bottom, box.bottom, 1e-6)
    }

    @Test
    fun `a wide picture has grey above and below, and its boxes map back`() {
        val letterbox = Letterbox(1920, 1080, 640, 640)

        assertEquals(0, letterbox.left)
        assertEquals(140, letterbox.top)
        assertEquals(360, letterbox.contentHeight)
        assertBox(Box(0.25, 0.25, 0.5, 1.0), letterbox.boxOf(160f, 230f, 320f, 500f))
    }

    @Test
    fun `a tall picture has grey at its sides`() {
        val letterbox = Letterbox(1080, 1920, 640, 640)

        assertEquals(140, letterbox.left)
        assertEquals(360, letterbox.contentWidth)
        assertBox(Box(0.0, 0.5, 0.5, 0.75), letterbox.boxOf(140f, 320f, 320f, 480f))
        // What reaches into the grey is cut to the picture.
        assertBox(Box(0.0, 0.0, 1.0, 0.25), letterbox.boxOf(0f, 0f, 640f, 160f))
    }

    @Test
    fun `an input that is not square`() {
        val letterbox = Letterbox(640, 480, 320, 640)

        assertEquals(320, letterbox.contentWidth)
        assertEquals(240, letterbox.contentHeight)
        assertEquals(200, letterbox.top)
    }

    @Test
    fun `rows under the floor and empty boxes are left out, the surest first`() {
        val rows =
            floatArrayOf(
                0f, 0f, 10f, 10f, 0.2f, 1f, 9f,
                50f, 50f, 60f, 60f, 0.9f, 2f, 9f,
                20f, 20f, 30f, 30f, 0.04f, 3f, 9f,
                40f, 40f, 40f, 50f, 0.8f, 4f, 9f,
                Float.NaN, 0f, 10f, 10f, Float.NaN, 5f, 9f,
            )

        val found = decodeDetections(rows, 7, Letterbox(100, 100, 100, 100))

        assertEquals(listOf(2, 1), found.map { it.index })
        assertBox(Box(0.5, 0.5, 0.6, 0.6), found[0].box)
    }

    @Test
    fun `a row whose class is no number is left out`() {
        val rows =
            floatArrayOf(
                0f, 0f, 10f, 10f, 0.9f, Float.NaN,
                20f, 20f, 30f, 30f, 0.9f, Float.POSITIVE_INFINITY,
                40f, 40f, 50f, 50f, 0.9f, 1e20f,
                60f, 60f, 70f, 70f, 0.9f, 2f,
            )

        assertEquals(listOf(2), decodeDetections(rows, 6, Letterbox(100, 100, 100, 100)).map { it.index })
    }

    @Test
    fun `only a box that covers a better one by more than 0,7 goes, of any class`() {
        val best = Found(Box(0.0, 0.0, 0.5, 0.5), 0.9f, 0)
        val same = Found(Box(0.0, 0.0, 0.5, 0.45), 0.8f, 1)
        val beside = Found(Box(0.0, 0.0, 0.5, 0.3), 0.7f, 0)

        assertEquals(listOf(best, beside), withoutOverlaps(listOf(beside, same, best)))
    }

    @Test
    fun `the input tensor tells its layout`() {
        assertEquals(InputShape(320, 640, isPlanar = true), InputShape.of(intArrayOf(1, 3, 640, 320)))
        assertEquals(InputShape(320, 640, isPlanar = false), InputShape.of(intArrayOf(1, 640, 320, 3)))
        assertThrows(IllegalArgumentException::class.java) { InputShape.of(intArrayOf(1, 640, 320)) }
        assertThrows(IllegalArgumentException::class.java) { InputShape.of(intArrayOf(1, 1, 640, 320)) }
    }

    @Test
    fun `detections have three axes and six columns`() {
        assertEquals(true, isDetections(intArrayOf(1, 300, 38)))
        assertEquals(false, isDetections(intArrayOf(1, 300, 5)))
        assertEquals(false, isDetections(intArrayOf(1, 32, 160, 160)))
    }

    private class Model(
        val unit: String,
    ) {
        var fails = false
        var isClosed = false

        fun run(): String {
            check(!fails) { "broken" }

            return unit
        }
    }

    @Test
    fun `the first unit that loads and runs is taken, and left once`() {
        val made = mutableListOf<Model>()
        val fallback =
            Fallback(listOf("a", "b", "c"), { unit ->
                check(unit != "a") { "no" }
                Model(unit).also(made::add)
            }, { it.isClosed = true })

        assertEquals("b", fallback.run(Model::run))
        made[0].fails = true
        assertEquals("c", fallback.run(Model::run))
        assertEquals(true, made[0].isClosed)
        made[1].fails = true
        assertThrows(IllegalStateException::class.java) { fallback.run(Model::run) }
    }

    @Test
    fun `a failed run on the last unit does not end the model`() {
        val made = mutableListOf<Model>()
        val fallback = Fallback(listOf("a"), { unit -> Model(unit).also(made::add) }, { it.isClosed = true })

        made[0].fails = true
        assertThrows(IllegalStateException::class.java) { fallback.run(Model::run) }
        made[0].fails = false

        assertEquals("a", fallback.run(Model::run))
        assertEquals(false, made[0].isClosed)
    }

    @Test
    fun `a model that runs nowhere does not load`() {
        assertThrows(IllegalStateException::class.java) {
            Fallback<String, Model>(listOf("a", "b"), { error("no") }, {})
        }
    }

    @Test
    fun `heat of Android in Dart's words`() {
        assertEquals(
            listOf("normal", "light", "light", "serious", "critical", "critical", "critical"),
            (0..6).map(::heatOf),
        )
    }
}
