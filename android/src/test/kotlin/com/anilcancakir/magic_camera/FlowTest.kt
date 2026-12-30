package com.anilcancakir.magic_camera

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

private const val WIDTH = 360
private const val HEIGHT = 640

private const val TEXTURE_SIDE = 256

/** Smooth noise of several sizes, so that a place between two pixels has an exact value. */
private class Texture(
    seed: Long,
) {
    private val lattice =
        SeededRandom(seed).let { random -> DoubleArray(TEXTURE_SIDE * TEXTURE_SIDE) { random.next(1000) / 1000.0 } }

    fun grey(
        x: Double,
        y: Double,
    ): Double {
        val sum = 0.35 * noise(x, y, 6.0) + 0.35 * noise(x, y, 13.0) + 0.3 * noise(x, y, 37.0)

        return ((sum - 0.5) * 420 + 125).coerceIn(0.0, 255.0)
    }

    private fun noise(
        x: Double,
        y: Double,
        size: Double,
    ): Double {
        val left = floor(x / size + 90)
        val top = floor(y / size + 90)
        val across = eased(x / size + 90 - left)
        val down = eased(y / size + 90 - top)
        val column = left.toInt()
        val row = top.toInt()

        return (at(column, row) * (1 - across) + at(column + 1, row) * across) * (1 - down) +
            (at(column, row + 1) * (1 - across) + at(column + 1, row + 1) * across) * down
    }

    private fun eased(part: Double) = part * part * (3 - 2 * part)

    private fun at(
        column: Int,
        row: Int,
    ) = lattice[(row and TEXTURE_SIDE - 1) * TEXTURE_SIDE + (column and TEXTURE_SIDE - 1)]
}

/**
 * Where the camera stands before the texture: a place of it is turned and grown around the middle of
 * the picture, then shifted.
 */
private class Stand(
    val x: Double = 0.0,
    val y: Double = 0.0,
    val turn: Double = 0.0,
    val scale: Double = 1.0,
) {
    fun picture(place: Spot): Spot {
        val fromX = place.x - WIDTH / 2.0
        val fromY = place.y - HEIGHT / 2.0

        return Spot(
            scale * (cos(turn) * fromX - sin(turn) * fromY) + WIDTH / 2.0 + x,
            scale * (sin(turn) * fromX + cos(turn) * fromY) + HEIGHT / 2.0 + y,
        )
    }

    fun texture(place: Spot): Spot {
        val fromX = (place.x - WIDTH / 2.0 - x) / scale
        val fromY = (place.y - HEIGHT / 2.0 - y) / scale

        return Spot(
            cos(turn) * fromX + sin(turn) * fromY + WIDTH / 2.0,
            -sin(turn) * fromX + cos(turn) * fromY + HEIGHT / 2.0,
        )
    }
}

private val wall = Texture(7)
private val other = Texture(99)

private fun seen(
    stand: Stand,
    texture: Texture = wall,
) = ByteArray(WIDTH * HEIGHT) { at ->
    val place = stand.texture(Spot(at % WIDTH + 0.5, at / WIDTH + 0.5))
    texture.grey(place.x, place.y).roundToInt().toByte()
}

/** This picture with a rectangle laid over it. */
private fun ByteArray.covered(
    area: PixelBox,
    cover: (Int) -> Byte,
): ByteArray {
    val picture = copyOf()
    for (y in area.top until area.top + area.height) {
        for (x in area.left until area.left + area.width) picture[y * WIDTH + x] = cover(y * WIDTH + x)
    }

    return picture
}

private fun FlowTracker.follow(picture: ByteArray) = follow(picture, WIDTH, HEIGHT)

/** In pixels of the made picture, by number. */
private val FlowFound.places: Map<Int, Spot>
    get() =
        numbers.indices.associate {
            numbers[it] to Spot(points[2 * it].toDouble() * WIDTH, points[2 * it + 1].toDouble() * HEIGHT)
        }

/** How far the points that went on lie from where the camera's stand puts them, from the smallest. */
private fun errors(
    before: FlowFound,
    from: Stand,
    now: FlowFound,
    to: Stand,
): List<Double> {
    val old = before.places

    return now.places
        .mapNotNull { (number, place) ->
            old[number]?.let {
                val expected = to.picture(from.texture(it))
                hypot(place.x - expected.x, place.y - expected.y)
            }
        }.sorted()
}

private val List<Double>.median get() = this[size / 2]

private val List<Double>.late get() = this[size * 95 / 100]

/** The same made scenes and limits as test/darwin/flow/main.swift. */
class FlowTest {
    /** Follows a walk whose step is the same from each picture to the next. */
    private fun walk(
        name: String,
        pictures: Int = 8,
        stand: (Double) -> Stand,
    ) {
        val tracker = FlowTracker()
        var before = tracker.follow(seen(stand(0.0)))
        val all = mutableListOf<Double>()
        var kept = 1.0
        val born = before.numbers.toMutableSet()
        var newest = before.numbers.max()
        for (step in 1 until pictures) {
            val now = tracker.follow(seen(stand(step.toDouble())))
            val found = errors(before, stand(step - 1.0), now, stand(step.toDouble()))
            all += found
            kept = minOf(kept, found.size.toDouble() / before.numbers.size)
            val fresh = now.numbers.toSet() - before.numbers.toSet()
            assertTrue("$name: no number comes twice", fresh.none { it in born })
            assertTrue("$name: the numbers rise", fresh.all { it > newest })
            assertEquals("$name: the oldest first", now.numbers.sorted(), now.numbers.toList())
            born += fresh
            newest = maxOf(newest, fresh.maxOrNull() ?: newest)
            before = now
        }
        all.sort()
        println(
            "%s: median %.3f px, 95%% under %.3f, worst %.2f, at least %.0f%% go on, %d points"
                .format(name, all.median, all.late, all.last(), kept * 100, before.numbers.size),
        )
        assertTrue("$name: the points are where the picture went", all.median < 0.3 && all.late < 1)
        assertTrue("$name: most of them go on", kept > 0.6 && before.numbers.size > 200)
    }

    @Test
    fun `a still camera`() = walk("still", 4) { Stand() }

    @Test
    fun `a slow sweep`() = walk("a slow sweep") { Stand(x = 3.3 * it, y = -2.7 * it) }

    @Test
    fun `a fast sweep`() = walk("a fast sweep") { Stand(x = 25 * it) }

    @Test
    fun `a fast sweep across`() = walk("a fast sweep across") { Stand(x = -17.7 * it, y = 17.7 * it) }

    @Test
    fun `a turn`() = walk("a turn") { Stand(turn = 0.03 * it) }

    @Test
    fun `coming nearer`() = walk("coming nearer") { Stand(scale = 1.03.pow(it)) }

    @Test
    fun `going away`() = walk("going away") { Stand(scale = 0.97.pow(it)) }

    @Test
    fun `all at once`() =
        walk("all at once") { Stand(x = 9 * it, y = 6 * it, turn = -0.02 * it, scale = 1.015.pow(it)) }

    @Test
    fun `corners lie apart and two to a cell`() {
        val places =
            FlowTracker()
                .follow(seen(Stand()))
                .places.values
                .toList()
        val held = places.groupingBy { it.y.toInt() / 30 * 100 + it.x.toInt() / 30 }.eachCount()

        assertEquals(2, held.values.max())
        assertTrue("${held.size} cells", held.size > 200)
        for ((at, one) in places.withIndex()) {
            for (two in places.drop(at + 1)) assertTrue(hypot(one.x - two.x, one.y - two.y) > 7.99)
        }
    }

    @Test
    fun `one flat colour has no corners`() {
        assertEquals(0, FlowTracker().follow(ByteArray(WIDTH * HEIGHT) { 90 }).numbers.size)
    }

    @Test
    fun `a cover takes its points and leaves the others`() {
        val strange = seen(Stand(), other)
        val covers =
            mapOf<String, (Int) -> Byte>(
                "a flat cover" to { 125 },
                "a dark cover" to { 8 },
                "another thing" to { strange[it] },
            )
        for ((name, cover) in covers) {
            val tracker = FlowTracker()
            val old = tracker.follow(seen(Stand())).places
            val now = tracker.follow(seen(Stand(x = 2.0)).covered(PixelBox(90, 150, 180, 240), cover)).places
            // The points whose whole window is under the cover.
            val under = old.filterValues { it.x > 98 && it.x < 262 && it.y > 158 && it.y < 382 }
            val left = under.keys.count { it in now }
            // Out of reach of the patch in the smallest size, which is 60 pixels of the full one to a side.
            val beside = old.filterValues { it.x < 30 || it.x > 330 }
            val stayed = beside.keys.count { it in now }

            // A few of another thing look alike by chance.
            assertTrue("$name: $left of ${under.size} left", under.size > 50 && left * 20 <= under.size)
            assertTrue("$name: $stayed of ${beside.size} stayed", beside.size > 20 && stayed * 10 > beside.size * 9)
        }
    }

    @Test
    fun `nothing goes on into another picture`() {
        val tracker = FlowTracker()
        val before = tracker.follow(seen(Stand())).numbers
        val went = tracker.follow(seen(Stand(), other)).numbers.count { it in before }

        assertTrue("$went went on", went * 50 <= before.size)
    }

    @Test
    fun `a point that leaves the picture is gone`() {
        val tracker = FlowTracker()
        val first = tracker.follow(seen(Stand())).places
        val second = tracker.follow(seen(Stand(x = 25.0))).places

        assertTrue(first.filterValues { it.x > 336 }.keys.none { it in second })
        assertTrue(second.values.all { it.x > 0 && it.x < WIDTH && it.y > 0 && it.y < HEIGHT })
    }

    @Test
    fun `the points go on over a dropped picture and start anew when told`() {
        val tracker = FlowTracker()
        val first = tracker.follow(seen(Stand()))
        val stand = Stand(x = 12.0, y = 8.0)
        val later = tracker.follow(seen(stand))
        val found = errors(first, Stand(), later, stand)
        assertTrue(found.size > first.numbers.size * 7 / 10 && found.median < 0.3)

        tracker.restart()
        val anew = tracker.follow(seen(stand))
        assertTrue(anew.numbers.size > 200 && anew.numbers.min() > later.numbers.max())

        val across = tracker.follow(seen(Stand()).reversedArray(), HEIGHT, WIDTH)
        assertTrue(across.numbers.size > 100 && across.numbers.min() > anew.numbers.max())

        // Another detector, as after a new opening.
        assertTrue(FlowTracker().follow(seen(Stand())).numbers.min() > across.numbers.max())
    }

    // ---------------------------------------------------------------------------
    // The sensor
    // ---------------------------------------------------------------------------

    @Test
    fun `turnings in the axes of the picture`() {
        // The device's right, up and out of the screen are turned about one by one. Told is about which
        // axis of the picture that is, by hand, for the picture's top at the device's top, right, bottom
        // and left.
        val back =
            listOf(
                listOf(listOf(1, 0, 0), listOf(0, -1, 0), listOf(0, 0, -1)),
                listOf(listOf(0, -1, 0), listOf(-1, 0, 0), listOf(0, 0, -1)),
                listOf(listOf(-1, 0, 0), listOf(0, 1, 0), listOf(0, 0, -1)),
                listOf(listOf(0, 1, 0), listOf(1, 0, 0), listOf(0, 0, -1)),
            )
        val front =
            listOf(
                listOf(listOf(-1, 0, 0), listOf(0, -1, 0), listOf(0, 0, 1)),
                listOf(listOf(0, -1, 0), listOf(1, 0, 0), listOf(0, 0, 1)),
                listOf(listOf(1, 0, 0), listOf(0, 1, 0), listOf(0, 0, 1)),
                listOf(listOf(0, 1, 0), listOf(-1, 0, 0), listOf(0, 0, 1)),
            )
        for ((isFront, all) in listOf(false to back, true to front)) {
            for (turns in 0..3) {
                for (axis in 0..2) {
                    val part = { one: Int -> if (one == axis) 1.0 else 0.0 }
                    assertArrayEquals(
                        "front $isFront, $turns quarter turns, axis $axis",
                        all[turns][axis].map { it.toDouble() }.toDoubleArray(),
                        pictureTurning(part(0), part(1), part(2), turns, isFront),
                        1e-9,
                    )
                }
            }
        }

        assertArrayEquals(doubleArrayOf(3.0, 4.0, -12.0), pictureTurning(3.0, -4.0, 12.0, 0, false), 1e-9)
        assertArrayEquals(DoubleArray(3), pictureTurning(0.0, 0.0, 0.0, 1, true), 0.0)
    }

    private fun turning(at: Int) = Turning(at.toLong(), 0f, 0f, 0f)

    @Test
    fun `each report gets the turnings since the last`() {
        val log = TurnLog()
        assertTrue(log.after(null).isEmpty())
        for (at in 1..5) log.add(turning(at))

        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), log.after(null).map { it.at })
        assertEquals(listOf(4L, 5L), log.after(3).map { it.at })
        assertTrue(log.after(5).isEmpty())
    }

    @Test
    fun `without a reader the oldest turnings go`() {
        val log = TurnLog()
        for (at in 0 until 5000) log.add(turning(at))

        assertEquals(TurnLog.MOST, log.after(null).size)
        assertEquals(4999L, log.after(null).last().at)
    }

    @Test
    fun `no turning is lost or told twice while the sensor writes`() {
        val log = TurnLog()
        val writer = Thread { for (at in 0 until 900) log.add(turning(at)) }
        writer.start()
        val told = mutableListOf<Turning>()
        while (writer.isAlive) told += log.after(told.lastOrNull()?.at)
        told += log.after(told.lastOrNull()?.at)

        assertEquals((0L until 900L).toList(), told.map { it.at })
    }

    @Test
    fun `turnings travel on the clock of the pictures`() {
        // 100 s after the boot, 40 of them asleep.
        val samples = listOf(Turning(100_000_000_000, 3f, -4f, 12f), Turning(100_010_000_000, 0f, 0f, 1f))

        assertArrayEquals(
            doubleArrayOf(60_000.0, 3.0, 4.0, -12.0, 60_010.0, 0.0, 0.0, -1.0),
            turnRows(samples, asleepNanos = 40_000_000_000, quarterTurns = 0, isFront = false),
            1e-6,
        )
        assertEquals(100_000.0, turnRows(samples, 0, 0, false)[0], 1e-6)
        assertEquals(0, turnRows(emptyList(), 0, 0, false).size)
    }

    @Test
    fun `the clock of a picture is read from it, whatever the phone says`() {
        val second = 1_000_000_000L
        val now = 7_200 * second
        val aMomentAgo = second / 20

        for (says in listOf(true, false)) {
            assertTrue(countsSleep(now - aMomentAgo, now, 3_600 * second, says))
            assertFalse(countsSleep(now - 3_600 * second - aMomentAgo, now, 3_600 * second, says))
            assertEquals("too near to tell", says, countsSleep(now - aMomentAgo, now, second / 10, says))
        }
    }

    @Test
    fun `the focal length in both sides`() {
        // 90 degrees across: half the width is as long as the way to the picture.
        assertArrayEquals(doubleArrayOf(0.5, 0.28125), pictureFocal(90.0, 1080, 1920), 1e-9)
    }

    // ---------------------------------------------------------------------------
    // From the camera's frame
    // ---------------------------------------------------------------------------

    /**
     * A brightness plane as the camera delivers it, [grow] times as large as [picture] and turned by
     * [quarterTurns] to the left, with a border of [MARGIN] pixels that no use case sees.
     */
    private fun frameOf(
        picture: ByteArray,
        quarterTurns: Int = 0,
        grow: Int = 3,
    ): Pair<Plane, PixelBox> {
        val isOnItsSide = quarterTurns % 2 == 1
        val across = (if (isOnItsSide) HEIGHT else WIDTH) * grow
        val down = (if (isOnItsSide) WIDTH else HEIGHT) * grow
        val stride = across + 2 * MARGIN + 14
        val bytes = ByteBuffer.allocateDirect(stride * (down + 2 * MARGIN))
        for (y in 0 until down) {
            for (x in 0 until across) {
                val spot = Spot((x + 0.5) / across, (y + 0.5) / down).turned(quarterTurns)
                val at = (spot.y * HEIGHT).toInt() * WIDTH + (spot.x * WIDTH).toInt()
                bytes.put((y + MARGIN) * stride + x + MARGIN, picture[at])
            }
        }

        return Plane(bytes, stride, 1) to PixelBox(MARGIN, MARGIN, across, down)
    }

    private fun FlowAnalyser.analyse(
        frame: Pair<Plane, PixelBox>,
        quarterTurns: Int = 0,
    ): FlowFound {
        take(frame.first, frame.second, quarterTurns)

        return follow()
    }

    @Test
    fun `a frame of the camera is made upright and small`() {
        val picture = seen(Stand())
        val expected = FlowTracker().follow(picture)
        for (turns in 0..3) {
            val found = FlowAnalyser().analyse(frameOf(picture, turns), turns)

            assertArrayEquals("$turns quarter turns", expected.points, found.points, 0f)
        }
    }

    @Test
    fun `a size that does not divide keeps its mean and its places`() {
        val width = 480
        val height = 640
        val plane = Plane(ByteBuffer.allocateDirect(width * height), width, 1)
        for (at in 0 until width * height) plane.buffer.put(at, (at % width / 2).toByte())
        val copy = greyCopy(plane, PixelBox(0, 0, width, height), 0, ByteArray(0))

        assertEquals(360, copy.width)
        assertEquals(480, copy.height)
        for (x in 0 until 360) {
            // The middle of the small pixel, in the large picture.
            val expected = ((x + 0.5) * 4 / 3 - 0.5) / 2 - 0.25
            assertTrue("column $x", abs((copy.pixels[200 * 360 + x].toInt() and 0xFF) - expected) < 0.8)
        }
    }

    @Test
    fun `a small frame stays as it is`() {
        val plane = Plane(ByteBuffer.wrap(ByteArray(320 * 240) { (it % 251).toByte() }), 320, 1)
        val copy = greyCopy(plane, PixelBox(0, 0, 320, 240), 0, ByteArray(0))

        assertEquals(320, copy.width)
        assertArrayEquals(plane.buffer.array(), copy.pixels)
    }

    @Test
    fun `a camera that turns starts anew and one that does not goes on`() {
        val analyser = FlowAnalyser()
        val stand = Stand(x = 7.0, y = -4.0)
        val first = analyser.analyse(frameOf(seen(Stand())))
        val second = analyser.analyse(frameOf(seen(stand)))
        val found = errors(first, Stand(), second, stand)
        assertTrue(found.size > 200 && found.median < 0.3 && found.late < 1)

        // Half round, to the same size, and the same picture upright.
        val third = analyser.analyse(frameOf(seen(stand), 2), 2)
        assertTrue(third.numbers.min() > second.numbers.max())
        assertArrayEquals(third.numbers, analyser.analyse(frameOf(seen(stand), 2), 2).numbers)
    }

    @Test
    fun `points are places of the picture, which is larger than the frame`() {
        val found = FlowFound(intArrayOf(4, 9), floatArrayOf(0f, 0f, 0.5f, 1f)).within(Box(0.1, 0.2, 0.9, 0.7))

        assertArrayEquals(intArrayOf(4, 9), found.numbers)
        assertArrayEquals(floatArrayOf(0.1f, 0.2f, 0.5f, 0.7f), found.points, 1e-6f)
    }

    @Test
    fun `flow needs no library`() {
        val spec = DetectorSpec.listOf(listOf(mapOf("key" to "flow", "kind" to "flow", "every" to 33))).single()

        assertEquals(DetectorKind.FLOW, spec.kind)
        assertTrue(spec.kind.isAvailable)
        assertFalse(spec.kind.readsPhotos)
        assertTrue(DetectorKind.CODES.readsPhotos)
    }

    /** Tells the time on this machine, which is no phone, and holds nothing to it. */
    @Test
    fun `the time of a picture`() {
        val flat = PixelBox(0, 0, WIDTH, 270)
        val scenes =
            listOf<(ByteArray) -> ByteArray>({ it.covered(flat) { 125 } }, { it })
        for (scene in scenes) {
            val frames = List(20) { frameOf(scene(seen(Stand(x = 6.0 * it, y = -4.0 * it)))) }
            // There and back again, so that the film has no cut.
            val order = frames.indices + (1..18).reversed()
            val analyser = FlowAnalyser()
            val copies = mutableListOf<Double>()
            val times = mutableListOf<Double>()
            var points = 0
            for (at in 0 until 320) {
                val (plane, crop) = frames[order[at % order.size]]
                val start = System.nanoTime()
                analyser.take(plane, crop, 0)
                val copied = System.nanoTime()
                points = analyser.follow().numbers.size
                val end = System.nanoTime()
                // The first ones are compiled.
                if (at >= 120) {
                    copies += (copied - start) / 1e6
                    times += (end - start) / 1e6
                }
            }
            times.sort()
            copies.sort()
            println(
                "a picture of 1080 by 1920 with %d points: median %.2f ms, 95%% under %.2f, of them the grey copy %.2f"
                    .format(points, times.median, times.late, copies.median),
            )
        }
    }

    private companion object {
        const val MARGIN = 5
    }
}
