package com.anilcancakir.magic_camera

import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** One plane of a camera's frame. */
internal class Plane(
    val buffer: ByteBuffer,
    val rowStride: Int,
    val pixelStride: Int,
)

/** The long side of the copy that the sharpness of a box is read from. */
private const val SHARPNESS_SIDE = 160

/**
 * A copy of a camera's frame as its buffer lies, with even sides: the brightness of every pixel at
 * the start of [bytes], then V and U of every four.
 */
internal class Nv21(
    val width: Int,
    val height: Int,
    val bytes: ByteArray,
) {
    /** The sharpness of [box] alone, a part of the frame that [turns] make upright. */
    fun boxSharpness(
        box: Box,
        turns: Int,
    ): Double {
        val part = box.clamped().turned(-turns).toPixels(width, height)

        return sharpnessOf(
            greyOf(part.width, part.height, SHARPNESS_SIDE) { x, y ->
                bytes[(part.top + y) * width + part.left + x].toInt() and 0xFF
            },
        )
    }

    /**
     * Turned clockwise by [turns], with a long side of at most [side]. Only the small copy is ever
     * in colours, as the full one would take 4 bytes for each pixel of every analysed frame.
     */
    fun upright(
        turns: Int,
        side: Int,
    ): Pixels {
        val scale = min(1.0, side.toDouble() / max(width, height))
        val across = max(1, (width * scale).roundToInt())
        val down = max(1, (height * scale).roundToInt())
        val colours = IntArray(across * down)

        // Where the first pixel of the buffer goes, and the steps to the next one across and down.
        val quarter = turns.mod(4)
        val first: Int
        val right: Int
        val below: Int
        when (quarter) {
            0 -> {
                first = 0
                right = 1
                below = across
            }
            1 -> {
                first = down - 1
                right = down
                below = -1
            }
            2 -> {
                first = across * down - 1
                right = -1
                below = -across
            }
            else -> {
                first = (across - 1) * down
                right = -down
                below = 1
            }
        }
        for (y in 0 until down) {
            val top = y * height / down
            val bottom = (y + 1) * height / down
            val chroma = (height + (top + bottom) / 2 / 2) * width
            for (x in 0 until across) {
                val left = x * width / across
                val end = (x + 1) * width / across
                var sum = 0
                for (row in top until bottom) {
                    for (at in row * width + left until row * width + end) sum += bytes[at].toInt() and 0xFF
                }
                val count = (bottom - top) * (end - left)
                val colour = chroma + ((left + end) / 2 and 1.inv())
                colours[first + y * below + x * right] =
                    colourOf(
                        (sum + count / 2) / count,
                        (bytes[colour + 1].toInt() and 0xFF) - 128,
                        (bytes[colour].toInt() and 0xFF) - 128,
                    )
            }
        }

        return if (quarter % 2 == 1) Pixels(down, across, colours) else Pixels(across, down, colours)
    }

    companion object {
        /** How many bytes a frame of an even [width] and [height] takes. */
        fun sizeOf(
            width: Int,
            height: Int,
        ): Int = width * height * 3 / 2

        /**
         * Copies [crop] of a frame, moved and cut to even edges as four pixels share one colour.
         * [into] gives the bytes for a size.
         */
        fun copyOf(
            crop: PixelBox,
            luma: Plane,
            u: Plane,
            v: Plane,
            into: (size: Int) -> ByteArray,
        ): Nv21 {
            val left = crop.left and 1.inv()
            val top = crop.top and 1.inv()
            val width = crop.left + crop.width - left and 1.inv()
            val height = crop.top + crop.height - top and 1.inv()
            val bytes = into(sizeOf(width, height))

            // Whole rows at once: a read of every single byte of a direct buffer is slow.
            val lumaRow = Row(luma, width)
            for (y in 0 until height) lumaRow.copy(top + y, left, bytes, y * width, 1)
            val vRow = Row(v, width / 2)
            val uRow = Row(u, width / 2)
            for (y in 0 until height / 2) {
                val at = (height + y) * width
                vRow.copy(top / 2 + y, left / 2, bytes, at, 2)
                uRow.copy(top / 2 + y, left / 2, bytes, at + 1, 2)
            }

            return Nv21(width, height, bytes)
        }
    }
}

/** Reads rows of [count] samples of [plane]. The frame's own buffer keeps its position for other readers. */
private class Row(
    private val plane: Plane,
    private val count: Int,
) {
    private val buffer = plane.buffer.duplicate()

    private val samples = ByteArray((count - 1) * plane.pixelStride + 1)

    fun copy(
        row: Int,
        column: Int,
        into: ByteArray,
        at: Int,
        step: Int,
    ) {
        buffer.position(row * plane.rowStride + column * plane.pixelStride)
        if (plane.pixelStride == 1 && step == 1) {
            buffer.get(into, at, count)
            return
        }

        buffer.get(samples)
        for (i in 0 until count) into[at + i * step] = samples[i * plane.pixelStride]
    }
}

/** Of a camera, which uses the full range of JPEG: [u] and [v] are around 0. */
private fun colourOf(
    luma: Int,
    u: Int,
    v: Int,
): Int {
    val full = (luma shl 16) + 32768
    val red = (full + 91881 * v shr 16).coerceIn(0, 255)
    val green = (full - 22554 * u - 46802 * v shr 16).coerceIn(0, 255)
    val blue = (full + 116130 * u shr 16).coerceIn(0, 255)

    return 0xFF shl 24 or (red shl 16) or (green shl 8) or blue
}
