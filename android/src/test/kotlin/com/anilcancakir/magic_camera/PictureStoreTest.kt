package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PictureStoreTest {
    private var now = 0L
    private val raw = RawFrame { now }

    /** What waits for the queue. */
    private val waiting = ArrayDeque<Runnable>()
    private val steps = mutableListOf<String>()
    private var isBroken = false

    private val store =
        PictureStore(
            raw,
            queue = waiting::add,
            encode = {
                steps += "encode"
                if (isBroken) null else picture(it.area)
            },
            cut = { _, cut ->
                steps += "raw frame free: ${isRawFree()}"
                steps += "cut ${cut.from} as ${cut.number}"
                if (isBroken) null else picture(cut.area)
            },
        )

    private fun isRawFree(): Boolean = raw.take().also { if (it) raw.release() }

    private fun picture(area: Box) = KeptPicture(ByteArray(0), 0, false, area)

    private fun cut(
        from: Long,
        number: Long,
    ) = Cut(from, number, Box(0.0, 0.0, 0.5, 0.5), 480)

    private fun hold(frame: Long) {
        assertTrue(raw.take())
        raw.hold(frame, Raw(Nv21(2, 2, ByteArray(6)), 0, Box.WHOLE))
    }

    private fun keep(
        frame: Long,
        number: Long,
    ): Boolean {
        hold(frame)

        return keep(frame, number, emptyList(), emptyList())
    }

    private fun keep(
        frame: Long?,
        number: Long?,
        cuts: List<Cut>,
        drop: List<Long>,
    ): Boolean {
        var answer: Boolean? = null
        store.keep(frame, number, cuts, drop) { answer = it }
        while (waiting.isNotEmpty()) waiting.removeFirst().run()

        return answer!!
    }

    @Test
    fun `a frame that is asked for in time is kept, however long the queue is`() {
        hold(1)
        var answer: Boolean? = null
        store.keep(1, 10, emptyList(), emptyList()) { answer = it }

        now = 5_000
        assertFalse(raw.take())
        waiting.removeFirst().run()

        assertEquals(true, answer)
        assertNotNull(store[10])
        assertTrue(raw.take())
    }

    @Test
    fun `a frame that is not wanted does not wait for the queue`() {
        hold(1)
        store.keep(1, null, listOf(cut(10, 12)), emptyList()) {}
        assertEquals(1, waiting.size)
        hold(2)

        var answer: Boolean? = null
        store.keep(2, null, emptyList(), emptyList()) { answer = it }

        assertEquals(true, answer)
        assertEquals(1, waiting.size)
        assertTrue(raw.take())
    }

    @Test
    fun `keeps the frame, then cuts from a picture that goes with the same call`() {
        assertTrue(keep(frame = 1, number = 10))
        hold(2)
        steps.clear()

        assertTrue(keep(2, 11, listOf(cut(10, 12)), listOf(10)))

        assertEquals(listOf("encode", "raw frame free: true", "cut 10 as 12"), steps)
        assertNull(store[10])
        assertEquals(Box.WHOLE, store[11]!!.area)
        assertEquals(0.5, store[12]!!.area.right, 0.0)
        assertTrue(raw.take())
    }

    @Test
    fun `a frame that is not wanted is let go of`() {
        hold(1)

        assertTrue(keep(1, null, emptyList(), emptyList()))

        assertTrue(steps.isEmpty())
        assertTrue(raw.take())
    }

    @Test
    fun `a call without a frame leaves the held one alone`() {
        hold(1)

        assertTrue(keep(null, null, emptyList(), listOf(9)))

        assertFalse(raw.take())
    }

    @Test
    fun `a frame that is gone is not kept, and the rest is done`() {
        keep(frame = 1, number = 10)
        hold(3)

        assertFalse(keep(2, 11, listOf(cut(10, 12)), listOf(10)))

        assertNull(store[10])
        assertNull(store[11])
        assertNotNull(store[12])
        assertFalse(raw.take())
    }

    @Test
    fun `what fails is not there, and the frame is free again`() {
        keep(frame = 1, number = 10)
        hold(2)
        isBroken = true

        assertFalse(keep(2, 11, listOf(cut(10, 12)), listOf(10)))

        assertNull(store[10])
        assertNull(store[11])
        assertNull(store[12])
        assertTrue(raw.take())
    }

    @Test
    fun `a cut of a picture that is not there makes none`() {
        assertTrue(keep(null, null, listOf(cut(10, 12)), emptyList()))

        assertNull(store[12])
    }

    @Test
    fun `clear forgets every picture`() {
        keep(frame = 1, number = 10)

        store.clear()

        assertNull(store[10])
    }

    @Test
    fun `a place of the whole picture in one that shows a part`() {
        val place = picture(Box(0.25, 0.5, 0.75, 1.0)).placeOf(Box(0.5, 0.25, 1.0, 0.75))

        assertEquals(Box(0.5, 0.0, 1.0, 0.5), place)
    }

    @Test
    fun `the size of a cut is upright and never enlarged`() {
        assertEquals(480 to 240, uprightSize(1000, 500, turns = 0, maxSide = 480))
        assertEquals(240 to 480, uprightSize(1000, 500, turns = 3, maxSide = 480))
        assertEquals(500 to 1000, uprightSize(1000, 500, turns = 1, maxSide = 2000))
        assertEquals(480 to 1, uprightSize(4000, 2, turns = 2, maxSide = 480))
    }
}
