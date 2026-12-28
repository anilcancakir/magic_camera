package com.anilcancakir.magic_camera

import kotlin.math.max

// How a part of a kept picture becomes a cut-out or a region, without Android.
// tool/make_picture_fixtures.py is the reference, and Composer.swift does the same, pixel for pixel.

/** A picture of `0xAARRGGBB` pixels, row by row from its top left. */
internal class Pixels(
    val width: Int,
    val height: Int,
    val colours: IntArray,
)

private const val DARK = 0xFF shl 24
private const val LIGHT = -1

/** 5 by 7 dots, a row per number, the highest bit at the left. */
private val DIGITS =
    arrayOf(
        intArrayOf(14, 17, 19, 21, 25, 17, 14),
        intArrayOf(4, 12, 4, 4, 4, 4, 14),
        intArrayOf(14, 17, 1, 2, 4, 8, 31),
        intArrayOf(31, 2, 4, 2, 1, 17, 14),
        intArrayOf(2, 6, 10, 18, 31, 2, 2),
        intArrayOf(31, 16, 30, 1, 1, 17, 14),
        intArrayOf(6, 8, 16, 30, 17, 17, 14),
        intArrayOf(31, 1, 2, 4, 8, 8, 8),
        intArrayOf(14, 17, 17, 14, 17, 17, 14),
        intArrayOf(14, 17, 17, 15, 1, 2, 12),
    )

/** The whole pixels of a buffer of [width] by [height] that show [area] of the upright picture. */
internal fun bufferRect(
    area: Box,
    turns: Int,
    isMirrored: Boolean,
    width: Int,
    height: Int,
): PixelBox {
    val unmirrored = if (isMirrored) Box(1 - area.right, area.top, 1 - area.left, area.bottom) else area

    return unmirrored.turned(-turns).toPixels(width, height)
}

/**
 * [part] of a buffer turned clockwise by [turns], flipped when mirrored, and scaled to [width] by
 * [height] below [pad] dark rows. Then the [outlines] (left, top, right, bottom of each) and the
 * [plates] (x, y, size of a dot, number of each), in pixels of the answer.
 */
internal fun compose(
    part: Pixels,
    turns: Int,
    isMirrored: Boolean,
    width: Int,
    height: Int,
    pad: Int = 0,
    line: Int = 1,
    outlines: IntArray = IntArray(0),
    plates: IntArray = IntArray(0),
): Pixels {
    val picture = Pixels(width, height + pad, IntArray(width * (height + pad)))
    picture.colours.fill(DARK, 0, width * pad)
    scale(part, turns.mod(4), isMirrored, picture, pad)
    for (i in outlines.indices step 4) {
        val box = PixelEdges(outlines[i], outlines[i + 1], outlines[i + 2], outlines[i + 3])
        picture.ring(box, 0, line, DARK)
        picture.ring(box, line, 3 * line, LIGHT)
        picture.ring(box, 3 * line, 4 * line, DARK)
    }
    for (i in plates.indices step 4) picture.plate(plates[i], plates[i + 1], plates[i + 2], plates[i + 3])

    return picture
}

/** Each pixel is the rounded mean of the whole source pixels it starts in. */
private fun scale(
    part: Pixels,
    turns: Int,
    isMirrored: Boolean,
    into: Pixels,
    pad: Int,
) {
    // 1. Read turned in place, as a turned copy of a large part costs as much memory again: the
    // first pixel of the upright part, and the steps to the next one across and down.
    val isOnItsSide = turns % 2 == 1
    val across = if (isOnItsSide) part.height else part.width
    val down = if (isOnItsSide) part.width else part.height
    var first: Int
    var right: Int
    val below: Int
    when (turns) {
        0 -> {
            first = 0
            right = 1
            below = part.width
        }
        1 -> {
            first = (part.height - 1) * part.width
            right = -part.width
            below = 1
        }
        2 -> {
            first = part.width * part.height - 1
            right = -1
            below = -part.width
        }
        else -> {
            first = part.width - 1
            right = part.width
            below = -1
        }
    }
    if (isMirrored) {
        first += (across - 1) * right
        right = -right
    }

    // 2. The mean of every span.
    val width = into.width
    val height = into.height - pad
    val source = part.colours
    for (y in 0 until height) {
        val top = y * down / height
        val bottom = max(top + 1, (y + 1) * down / height)
        for (x in 0 until width) {
            val left = x * across / width
            val end = max(left + 1, (x + 1) * across / width)
            var red = 0
            var green = 0
            var blue = 0
            for (v in top until bottom) {
                var at = first + v * below + left * right
                for (u in left until end) {
                    val colour = source[at]
                    red += colour shr 16 and 0xFF
                    green += colour shr 8 and 0xFF
                    blue += colour and 0xFF
                    at += right
                }
            }
            val count = (bottom - top) * (end - left)
            into.colours[(pad + y) * width + x] =
                DARK or
                ((red + count / 2) / count shl 16) or
                ((green + count / 2) / count shl 8) or
                (blue + count / 2) / count
        }
    }
}

private class PixelEdges(
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
)

private fun Pixels.fill(
    left: Int,
    top: Int,
    right: Int,
    bottom: Int,
    colour: Int,
) {
    val from = left.coerceIn(0, width)
    val to = right.coerceIn(from, width)
    for (y in top.coerceAtLeast(0) until bottom.coerceAtMost(height)) {
        colours.fill(colour, y * width + from, y * width + to)
    }
}

/** The pixels more than [inner] and at most [outer] outside [box]. */
private fun Pixels.ring(
    box: PixelEdges,
    inner: Int,
    outer: Int,
    colour: Int,
) {
    fill(box.left - outer, box.top - outer, box.right + outer, box.top - inner, colour)
    fill(box.left - outer, box.bottom + inner, box.right + outer, box.bottom + outer, colour)
    fill(box.left - outer, box.top - inner, box.left - inner, box.bottom + inner, colour)
    fill(box.right + inner, box.top - inner, box.right + outer, box.bottom + inner, colour)
}

private fun Pixels.plate(
    x: Int,
    y: Int,
    dot: Int,
    number: Int,
) {
    val text = number.toString()
    val right = x + (6 * text.length + 1) * dot
    val bottom = y + 9 * dot
    val edge = max(1, dot / 2)
    fill(x, y, right, bottom, DARK)
    fill(x + edge, y + edge, right - edge, bottom - edge, LIGHT)
    text.forEachIndexed { place, digit ->
        DIGITS[digit - '0'].forEachIndexed { row, bits ->
            for (column in 0 until 5) {
                if (bits and (16 shr column) == 0) continue
                val left = x + (1 + 6 * place + column) * dot
                fill(left, y + (1 + row) * dot, left + dot, y + (2 + row) * dot, DARK)
            }
        }
    }
}
