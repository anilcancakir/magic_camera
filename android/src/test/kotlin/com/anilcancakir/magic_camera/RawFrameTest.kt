package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RawFrameTest {
    private var now = 0L
    private val frame = RawFrame { now }
    private val raw = Raw(Nv21(2, 2, ByteArray(6)), turns = 1, area = Box.WHOLE)

    @Test
    fun `one frame at a time, until Dart answered`() {
        assertTrue(frame.take())
        assertFalse(frame.take())

        frame.hold(7, raw)
        now = 999
        assertFalse(frame.take())

        assertSame(raw, frame.claim(7))
        assertNull(frame.claim(7))
        assertFalse(frame.take())
        frame.release()
        assertNull(frame.claim(7))
        assertTrue(frame.take())
    }

    @Test
    fun `a frame that nobody asks for is free after a second`() {
        frame.take()
        frame.hold(7, raw)
        now = 1_000

        assertTrue(frame.take())
        assertNull(frame.claim(7))
        // An analysis may take long, and its frame does not become free meanwhile.
        now = 60_000
        assertFalse(frame.take())
    }

    @Test
    fun `an answer that comes late still finds the frame that nobody replaced`() {
        frame.take()
        frame.hold(7, raw)
        now = 5_000

        assertSame(raw, frame.claim(7))
    }

    @Test
    fun `an answer for another frame changes nothing`() {
        frame.take()
        frame.hold(7, raw)

        frame.release(6)
        assertNull(frame.claim(6))
        assertFalse(frame.take())

        frame.release(7)
        assertTrue(frame.take())
        frame.release(7)
        assertFalse(frame.take())
    }

    @Test
    fun `a frame that is claimed is not replaced, whatever happens meanwhile`() {
        val bytes = frame.bytes(6)
        frame.take()
        frame.hold(7, raw)
        frame.claim(7)

        now = 5_000
        frame.clear()
        frame.rest()
        frame.forget()
        frame.release(7)

        assertFalse(frame.take())
        assertSame(bytes, frame.bytes(6))
        frame.release()
        assertTrue(frame.take())
    }

    @Test
    fun `the memory goes once no camera is open and nobody waits for the frame`() {
        val bytes = frame.bytes(6)
        frame.take()
        frame.hold(7, raw)

        frame.rest()
        now = 999
        frame.forget()
        assertSame(bytes, frame.bytes(6))

        now = 1_000
        frame.forget()
        assertNull(frame.claim(7))
        assertNotSame(bytes, frame.bytes(6))
    }

    @Test
    fun `the memory stays when a camera opens again`() {
        frame.rest()
        frame.take()
        val bytes = frame.bytes(6)
        frame.release()

        assertSame(bytes, frame.bytes(6))
        frame.rest()
        assertNotSame(bytes, frame.bytes(6))
    }

    @Test
    fun `a reset forgets what is held and leaves what is analysed`() {
        frame.take()
        frame.clear()
        assertFalse(frame.take())

        frame.hold(7, raw)
        frame.clear()
        assertNull(frame.claim(7))
        assertTrue(frame.take())
    }

    @Test
    fun `frames of one size share their memory`() {
        val bytes = frame.bytes(6)

        assertSame(bytes, frame.bytes(6))
        assertNotSame(bytes, frame.bytes(12))
        assertEquals(12, frame.bytes(12).size)
    }
}
