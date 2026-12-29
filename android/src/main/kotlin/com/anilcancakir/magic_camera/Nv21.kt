package com.anilcancakir.magic_camera

import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round
import kotlin.math.roundToInt

/** One plane of a camera's frame. */
internal class Plane(
    val buffer: ByteBuffer,
    val rowStride: Int,
    val pixelStride: Int,
)

/**
 * A copy of a camera's frame as its buffer lies, with even sides: the brightness of every pixel at
 * the start of [bytes], then V and U of every four.
 */
internal class Nv21(
    val width: Int,
    val height: Int,
    val bytes: ByteArray,
) {
    /**
     * The detail of [box] alone, a part of the frame that [turns] make upright, from every pixel it
     * touches: 0 for one flat colour, without an upper limit. It is the 90th percentile of the
     * variance of the Laplacian in tiles of 32 pixels, as OpenCV reads it, after an area mean has
     * made a box of a frame with a short side over 1440 pixels smaller by that share.
     */
    fun boxSharpness(
        box: Box,
        turns: Int,
    ): Double {
        val part = box.clamped().turned(-turns).toPixels(width, height)
        val bottom = part.top + part.height - 1
        val end = part.left + part.width - 1
        // The box upright: where its first pixel lies, and the steps to the next one across and down.
        val (first, right, below) =
            when (turns.mod(4)) {
                0 -> Triple(part.top * width + part.left, 1, width)
                1 -> Triple(bottom * width + part.left, -width, 1)
                2 -> Triple(bottom * width + end, -1, -width)
                else -> Triple(part.top * width + end, width, -1)
            }
        val isOnItsSide = turns.mod(2) == 1
        val short = min(width, height)
        val factor = if (short > DETAIL_SHORT_SIDE) DETAIL_SHORT_SIDE.toDouble() / short else 1.0
        val columns = sharesOf(if (isOnItsSide) part.height else part.width, factor)
        val rows = sharesOf(if (isOnItsSide) part.width else part.height, factor)

        val grey = FloatArray(columns.made * rows.made)
        for (i in rows.from.indices) {
            val row = first + rows.from[i] * below
            val start = rows.into[i] * columns.made
            val share = rows.weight[i]
            for (j in columns.from.indices) {
                val luma = bytes[row + columns.from[j] * right].toInt() and 0xFF
                grey[start + columns.into[j]] += share * columns.weight[j] * luma
            }
        }
        // Whole values, as OpenCV's picture of bytes holds them.
        for (i in grey.indices) grey[i] = round(grey[i])

        return detailOf(grey, columns.made, rows.made)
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
