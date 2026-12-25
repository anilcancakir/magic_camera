package com.anilcancakir.magic_camera

import java.util.concurrent.atomic.AtomicInteger

/** Lets one frame at a time through to a detector, and none sooner than [everyMs] after the one before. */
internal class FrameGate(
    private val everyMs: Long,
) {
    private var isBusy = false

    private var isClosed = false

    private var enteredAt: Long? = null

    @Synchronized
    fun enter(nowMs: Long): Boolean {
        if (isClosed || isBusy) return false
        if (enteredAt?.let { nowMs - it < everyMs } == true) return false

        isBusy = true
        enteredAt = nowMs

        return true
    }

    /**
     * Whether the result is still wanted. When it is not, the detector is no
     * longer used and the caller closes it.
     */
    @Synchronized
    fun leave(): Boolean {
        isBusy = false

        return !isClosed
    }

    /** Whether nothing is in flight. When something is, its [leave] tells to close the detector. */
    @Synchronized
    fun close(): Boolean {
        isClosed = true

        return !isBusy
    }
}

/** A frame that several detectors read, released by the last one. The one who makes it holds it first. */
internal class Shared(
    private val onReleased: () -> Unit,
) {
    private val holders = AtomicInteger(1)

    fun hold() {
        holders.incrementAndGet()
    }

    fun release() {
        if (holders.decrementAndGet() == 0) onReleased()
    }
}
