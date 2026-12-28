package com.anilcancakir.magic_camera

/** How long a frame waits for Dart to say what to do with it. */
private const val HOLD_LIMIT_MS = 1_000L

/** A frame in full size. */
internal class Raw(
    val image: Nv21,
    /** The clockwise turns that make it upright. */
    val turns: Int,
    /** The part of the upright picture it shows. */
    val area: Box,
)

/**
 * The one frame in full size that is held at a time, from its copy until Dart said whether to keep
 * it. Whoever finds it in use drops the frame it came with, so the camera never waits.
 *
 * It goes from free to taken (a detector analyses it), to held (Dart decides), to read (it is being
 * encoded) and back to free. On any thread.
 */
internal class RawFrame(
    private val now: () -> Long,
) {
    private enum class State {
        FREE,
        TAKEN,
        HELD,
        READ,
    }

    private var state = State.FREE

    private var number = 0L

    private var heldAt = 0L

    private var raw: Raw? = null

    private var bytes = ByteArray(0)

    /** Whether the caller has it now, until it calls [hold] or [release]. */
    @Synchronized
    fun take(): Boolean {
        val isForgotten = state == State.HELD && now() - heldAt >= HOLD_LIMIT_MS
        if (state != State.FREE && !isForgotten) return false

        state = State.TAKEN
        raw = null

        return true
    }

    /** The bytes to copy into, the same ones for every frame of one [size]. For the one who took it. */
    fun bytes(size: Int): ByteArray {
        if (bytes.size != size) bytes = ByteArray(size)

        return bytes
    }

    /** Holds what was taken as the frame [number]. */
    @Synchronized
    fun hold(
        number: Long,
        raw: Raw,
    ) {
        this.number = number
        this.raw = raw
        heldAt = now()
        state = State.HELD
    }

    /** Gives back what was taken. */
    @Synchronized
    fun release() = free()

    /** Lets go of the frame [number] if it is still held. */
    @Synchronized
    fun release(number: Long) {
        if (state == State.HELD && this.number == number) free()
    }

    /** What [read] makes of the frame [number], which is free afterwards. Null when it is gone. */
    fun <T> use(
        number: Long,
        read: (Raw) -> T,
    ): T? {
        val mine =
            synchronized(this) {
                if (state != State.HELD || this.number != number) return null
                state = State.READ
                raw!!
            }
        try {
            return read(mine)
        } finally {
            release()
        }
    }

    /** Forgets a held frame and its memory. One in use is given back by who uses it. */
    @Synchronized
    fun clear() {
        if (state == State.TAKEN || state == State.READ) return

        free()
        bytes = ByteArray(0)
    }

    private fun free() {
        state = State.FREE
        raw = null
    }
}
