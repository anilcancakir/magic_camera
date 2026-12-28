package com.anilcancakir.magic_camera

import java.util.concurrent.atomic.AtomicInteger

/** Lets one frame at a time through to a detector, and none sooner than [everyMs] after the one before. */
internal class FrameGate(
    everyMs: Long,
) {
    /** May change while frames come. */
    @Volatile
    var everyMs: Long = everyMs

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

    /** Whether the result is still wanted. */
    @Synchronized
    fun leave(): Boolean {
        isBusy = false

        return !isClosed
    }

    /** Lets nothing in any more, and makes what is in flight unwanted. */
    @Synchronized
    fun close() {
        isClosed = true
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
