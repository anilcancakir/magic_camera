package com.anilcancakir.magic_camera

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** A point of a picture, 0..1 from its top left. */
internal data class Spot(
    val x: Double,
    val y: Double,
) {
    /** Where it is once the picture is turned clockwise. */
    fun turned(quarterTurns: Int): Spot =
        when (quarterTurns.mod(4)) {
            0 -> this
            1 -> Spot(1 - y, x)
            2 -> Spot(1 - x, 1 - y)
            else -> Spot(y, 1 - x)
        }

    fun within(outer: Box): Spot = Spot(outer.left + x * outer.width, outer.top + y * outer.height)

    fun relativeTo(outer: Box): Spot = Spot((x - outer.left) / outer.width, (y - outer.top) / outer.height)

    fun clamped(): Spot = Spot(x.coerceIn(0.0, 1.0), y.coerceIn(0.0, 1.0))
}

/** A part of a picture, 0..1 from its top left. */
internal data class Box(
    val left: Double,
    val top: Double,
    val right: Double,
    val bottom: Double,
) {
    val width: Double get() = right - left

    val height: Double get() = bottom - top

    val hasCentreInside: Boolean get() = (left + right) / 2 in 0.0..1.0 && (top + bottom) / 2 in 0.0..1.0

    /** Where it is once the picture is turned clockwise. */
    fun turned(quarterTurns: Int): Box = mapped { it.turned(quarterTurns) }

    /** This part of [outer], as a part of what [outer] is a part of. */
    fun within(outer: Box): Box = mapped { it.within(outer) }

    /** The reverse of [within]. */
    fun relativeTo(outer: Box): Box = mapped { it.relativeTo(outer) }

    fun clamped(): Box = mapped { it.clamped() }

    /** The whole pixels it touches, at least one. */
    fun toPixels(
        width: Int,
        height: Int,
    ): PixelBox {
        // The small step keeps a rounding error from adding a row of pixels.
        val x = floor(left * width + 1e-6).toInt().coerceIn(0, width - 1)
        val y = floor(top * height + 1e-6).toInt().coerceIn(0, height - 1)

        return PixelBox(
            left = x,
            top = y,
            width = (ceil(right * width - 1e-6).toInt()).coerceIn(x + 1, width) - x,
            height = (ceil(bottom * height - 1e-6).toInt()).coerceIn(y + 1, height) - y,
        )
    }

    private fun mapped(move: (Spot) -> Spot): Box {
        val one = move(Spot(left, top))
        val other = move(Spot(right, bottom))

        return Box(min(one.x, other.x), min(one.y, other.y), max(one.x, other.x), max(one.y, other.y))
    }

    companion object {
        val WHOLE = Box(0.0, 0.0, 1.0, 1.0)

        /** The edges are pixels of a picture of [width] by [height]. */
        fun ofPixels(
            left: Int,
            top: Int,
            right: Int,
            bottom: Int,
            width: Int,
            height: Int,
        ): Box =
            Box(
                left.toDouble() / width,
                top.toDouble() / height,
                right.toDouble() / width,
                bottom.toDouble() / height,
            )
    }
}

internal data class PixelBox(
    val left: Int,
    val top: Int,
    val width: Int,
    val height: Int,
)

/** The clockwise turns that undo a display turned by [rotation], one of `Surface.ROTATION_0` to `ROTATION_270`. */
internal fun turnsAgainstDisplay(rotation: Int): Int = (4 - rotation) % 4

/** The power of two a picture may be shrunk by while it is decoded, and still have [maxSide] pixels. */
internal fun sampleSize(
    longestSide: Int,
    maxSide: Int?,
): Int {
    if (maxSide == null) return 1

    var sample = 1
    while (longestSide / (sample * 2) >= maxSide) sample *= 2

    return sample
}

/** How the texture becomes the picture. */
internal data class Placement(
    /** Upright. */
    val width: Int,
    /** Upright. */
    val height: Int,
    /** The clockwise turns that make the texture upright. */
    val quarterTurns: Int,
    /**
     * The clockwise turns that make the camera's buffer upright. The texture
     * differs from it where the camera's own turn is applied to it.
     */
    val bufferTurns: Int,
    val isMirrored: Boolean,
    /** The part of the picture that every use case sees. */
    val shared: Box,
) {
    companion object {
        /**
         * [width], [height] and [crop] are of the camera's buffer, and
         * [rotationDegrees] makes that upright. With [isTurnedByCamera] the
         * texture shows it as it is upright on a display that is not turned.
         */
        fun of(
            width: Int,
            height: Int,
            crop: Box,
            rotationDegrees: Int,
            isTurnedByCamera: Boolean,
            display: Int,
            isMirrored: Boolean,
        ): Placement {
            val turns = rotationDegrees / 90
            val isOnItsSide = turns % 2 == 1

            return Placement(
                width = if (isOnItsSide) height else width,
                height = if (isOnItsSide) width else height,
                quarterTurns = if (isTurnedByCamera) turnsAgainstDisplay(display) else turns,
                bufferTurns = turns,
                isMirrored = isMirrored,
                shared = crop.turned(turns),
            )
        }
    }
}
