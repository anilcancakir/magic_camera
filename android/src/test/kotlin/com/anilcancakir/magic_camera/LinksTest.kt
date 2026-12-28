package com.anilcancakir.magic_camera

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/** The same pictures and numbers as test/darwin/links/main.swift. */
class LinksTest {
    private fun picture(name: String): Grey {
        val bytes = File("../test/fixtures/links/$name.pgm").readBytes()
        val header = "P5\n270 360\n255\n".length

        return Grey(270, 360, IntArray(270 * 360) { bytes[header + it].toInt() and 0xFF })
    }

    private fun features(name: String) = FeatureReader.read(picture(name))

    /** The share of the links whose end lies within [reach] pixels of where [truth] puts it. */
    private fun right(
        points: FloatArray,
        reach: Double,
        truth: (Double, Double) -> Pair<Double, Double>,
    ): Double {
        var right = 0
        for (i in points.indices step 4) {
            val (x, y) = truth(points[i] * 270.0, points[i + 1] * 360.0)
            if (hypot(x - points[i + 2] * 270.0, y - points[i + 3] * 360.0) <= reach) right++
        }

        return if (points.isEmpty()) 0.0 else right.toDouble() / (points.size / 4)
    }

    /** As tool/make_link_fixtures.py moves the wall. */
    private fun turned(
        x: Double,
        y: Double,
    ): Pair<Double, Double> {
        val angle = 7 * Math.PI / 180
        val dx = x - 135
        val dy = y - 180

        return 135 + 30 + 1.08 * (dx * cos(angle) - dy * sin(angle)) to
            180 - 18 + 1.08 * (dx * sin(angle) + dy * cos(angle))
    }

    @Test
    fun `the seeded numbers and the sampling pattern`() {
        val random = SeededRandom(1)

        assertArrayEquals(intArrayOf(774, 153, 196, 870, 34), IntArray(5) { random.next(1000) })
        assertEquals(1024, FeatureReader.pattern.size)
        assertEquals(-48, FeatureReader.pattern.sum())
    }

    @Test
    fun `a moved picture links to the right places`() {
        val wall = features("wall")
        val moved = features("moved")

        assertEquals(599, wall.count)
        assertEquals(599, moved.count)
        val link = Linking.link(wall, moved, 270.0, 360.0)
        assertEquals(200, link.size / 4)
        assertTrue(right(link, 3.0, ::turned) > 0.95)
    }

    @Test
    fun `the time of features and links`() {
        val pictures = listOf("wall", "moved", "layers", "layers_moved", "other").map(::picture)
        val memory = FrameMemory()
        val times =
            (0 until 120)
                .map { i ->
                    val started = System.nanoTime()
                    memory.add(FeatureReader.read(pictures[i % pictures.size]), 270, 360)
                    (System.nanoTime() - started) / 1e6
                }.drop(20)
                .sorted()

        println("features and links: p50 ${times[times.size / 2]} ms, p95 ${times[times.size * 95 / 100]} ms")
        // Every third frame is a key frame, so the memory is in use while it is timed.
        assertEquals(40, memory.keyCount)
    }

    @Test
    fun `two surfaces`() {
        val link = Linking.link(features("layers"), features("layers_moved"), 270.0, 360.0)

        assertEquals(200, link.size / 4)
        assertTrue(right(link, 3.0) { x, y -> (if (y >= 180) x - 34 else x - 9) to y } > 0.95)
    }

    @Test
    fun `another scene does not link`() {
        assertTrue(Linking.link(features("wall"), features("other"), 270.0, 360.0).size / 4 < 10)
    }

    @Test
    fun `the last frames, the key frames and the pinned one`() {
        val memory = FrameMemory()
        val wall = features("wall")
        val moved = features("moved")
        val other = features("other")

        fun add(features: Features) = memory.add(features, 270, 360)
        val first = add(wall)
        assertTrue(first.isKey && first.links.isEmpty())
        val second = add(moved)
        assertTrue(second.frame > first.frame && !second.isKey)
        assertEquals(listOf(first.frame), second.links.map { it.frame })

        repeat(6) { add(other) }
        val back = add(moved)
        assertEquals(listOf(first.frame), back.links.map { it.frame })

        memory.pin(listOf(back.frame))
        repeat(6) { add(other) }
        assertTrue(add(wall).links.any { it.frame == back.frame })

        val dropped = (1..200).mapNotNull { add(other).dropped }
        assertEquals(60, memory.keyCount)
        // 216 frames made 72 key frames, and each that went was said once.
        assertEquals(12, dropped.toSet().size)
    }

    @Test
    fun `a link to a pinned frame carries every point`() {
        val memory = FrameMemory()
        val mark = memory.add(features("wall"), 270, 360)
        memory.pin(listOf(mark.frame))

        // A small mark has few of the points, so none is left out to it.
        val link = memory.add(features("moved"), 270, 360).links.first()

        assertTrue(link.points.size / 4 > 200)
    }
}
