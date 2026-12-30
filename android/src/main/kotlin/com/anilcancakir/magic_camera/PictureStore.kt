package com.anilcancakir.magic_camera

import java.util.concurrent.Executor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A picture that is kept of a track. */
internal class KeptPicture(
    val jpeg: ByteArray,
    /** The clockwise turns that make it upright. */
    val turns: Int,
    val isMirrored: Boolean,
    /** The part of the upright picture it shows. */
    val area: Box,
) {
    /** Where [area] of the whole upright picture lies in this one, as far as it is on it. */
    fun placeOf(area: Box): Box = area.relativeTo(this.area).clamped()
}

/** Cut [area] of the picture [from] as the picture [number], with no side longer than [maxSide]. */
internal class Cut(
    val from: Long,
    val number: Long,
    val area: Box,
    val maxSide: Int,
)

/** The upright size of a part of a buffer with no side longer than [maxSide], never enlarged. */
internal fun uprightSize(
    width: Int,
    height: Int,
    turns: Int,
    maxSide: Int,
): Pair<Int, Int> {
    val scale = min(1.0, maxSide.toDouble() / max(width, height))
    val across = max(1, (width * scale).roundToInt())
    val down = max(1, (height * scale).roundToInt())

    return if (turns % 2 == 0) across to down else down to across
}

/**
 * The kept pictures by the number Dart gave them, on [queue] but for [keep]. [encode] and [cut]
 * answer null for what failed, which is then not there, as Dart finds out when it asks for it.
 */
internal class PictureStore(
    private val raw: RawFrame,
    private val queue: Executor,
    private val encode: (Raw) -> KeptPicture?,
    private val cut: (KeptPicture, Cut) -> KeptPicture?,
) {
    private val pictures = HashMap<Long, KeptPicture>()

    operator fun get(number: Long): KeptPicture? = pictures[number]

    /**
     * Keeps the raw [frame] as the picture [number] and lets go of it either way, then cuts, then
     * drops. Calls [onDone] once, on [queue] or at once, with false when it was to be kept and is gone.
     */
    fun keep(
        frame: Long?,
        number: Long?,
        cuts: List<Cut>,
        drop: List<Long>,
        onDone: (Boolean) -> Unit,
    ) {
        if (number == null) frame?.let(raw::release)
        if (number == null && cuts.isEmpty() && drop.isEmpty()) return onDone(true)

        // Now, as its second must not run out while the queue is behind.
        val claimed = if (number == null) null else frame?.let(raw::claim)
        queue.execute {
            // First, because no other frame is analysed before the raw one is free.
            val isKept =
                try {
                    number == null || store(claimed, number)
                } finally {
                    if (claimed != null) raw.release()
                }
            change(cuts, drop)
            onDone(isKept)
        }
    }

    private fun change(
        cuts: List<Cut>,
        drop: List<Long>,
    ) {
        for (one in cuts) {
            val source = pictures[one.from] ?: continue
            cut(source, one)?.let { pictures[one.number] = it }
        }
        drop.forEach(pictures::remove)
    }

    private fun store(
        claimed: Raw?,
        number: Long,
    ): Boolean {
        val kept = claimed?.let(encode) ?: return false
        pictures[number] = kept

        return true
    }

    fun clear() = pictures.clear()
}
