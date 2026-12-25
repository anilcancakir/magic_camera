package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FrameGateTest {
    @Test
    fun `a frame that comes while one is in flight is dropped`() {
        val gate = FrameGate(everyMs = 0)

        assertTrue(gate.enter(0))
        assertFalse(gate.enter(1000))
        assertTrue(gate.leave())
        assertTrue(gate.enter(1001))
    }

    @Test
    fun `two frames are at least the interval apart`() {
        val gate = FrameGate(everyMs = 200)

        assertTrue(gate.enter(5000))
        gate.leave()

        assertFalse(gate.enter(5199))
        assertTrue(gate.enter(5200))
    }

    @Test
    fun `a closed gate lets nothing in`() {
        val gate = FrameGate(everyMs = 0)

        gate.close()

        assertFalse(gate.enter(0))
    }

    @Test
    fun `nobody wants what was in flight at the close`() {
        val gate = FrameGate(everyMs = 0)
        gate.enter(0)

        gate.close()

        assertFalse(gate.leave())
    }

    @Test
    fun `a shared frame is released once, by the last holder`() {
        var releases = 0
        val frame = Shared { releases++ }
        frame.hold()
        frame.hold()

        frame.release()
        frame.release()
        assertEquals(0, releases)

        frame.release()
        assertEquals(1, releases)
    }
}
