package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PictureStoreTest {
    private val raw = RawFrame { 0 }
    private val steps = mutableListOf<String>()
    private var isBroken = false

    private val store =
        PictureStore(
            raw,
            encode = {
                steps += "encode"
                if (isBroken) null else picture(it.area)
            },
            cut = { _, cut ->
                steps += "cut ${cut.from} as ${cut.number}"
                if (isBroken) null else picture(cut.area)
            },
        )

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

        return store.keep(frame, number, emptyList(), emptyList())
    }

    @Test
    fun `cuts from a picture that goes with the same call, then keeps the frame`() {
        assertTrue(keep(frame = 1, number = 10))
        hold(2)
        steps.clear()

        assertTrue(store.keep(2, 11, listOf(cut(10, 12)), listOf(10)))

        assertEquals(listOf("cut 10 as 12", "encode"), steps)
        assertNull(store[10])
        assertEquals(Box.WHOLE, store[11]!!.area)
        assertEquals(0.5, store[12]!!.area.right, 0.0)
        assertTrue(raw.take())
    }

    @Test
    fun `a frame that is not wanted is let go of`() {
        hold(1)

        assertTrue(store.keep(1, null, emptyList(), emptyList()))

        assertTrue(steps.isEmpty())
        assertTrue(raw.take())
    }

    @Test
    fun `a call without a frame leaves the held one alone`() {
        hold(1)

        assertTrue(store.keep(null, null, emptyList(), listOf(9)))

        assertFalse(raw.take())
    }

    @Test
    fun `a frame that is gone is not kept, and the rest is done`() {
        keep(frame = 1, number = 10)
        hold(3)

        assertFalse(store.keep(2, 11, listOf(cut(10, 12)), listOf(10)))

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

        assertFalse(store.keep(2, 11, listOf(cut(10, 12)), listOf(10)))

        assertNull(store[10])
        assertNull(store[11])
        assertNull(store[12])
        assertTrue(raw.take())
    }

    @Test
    fun `a cut of a picture that is not there makes none`() {
        assertTrue(store.keep(null, null, listOf(cut(10, 12)), emptyList()))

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
