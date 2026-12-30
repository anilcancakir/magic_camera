package com.anilcancakir.magic_camera

import kotlin.math.abs
import kotlin.math.atan
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tan

// What a SignalDetector reads, without Android. Signals.swift has the same formulas, and both are
// tested on the pictures of test/fixtures/signals with the same numbers.

/** A grey picture, 0..255, row by row from its top left. */
internal class Grey(
    val width: Int,
    val height: Int,
    val pixels: IntArray,
) {
    operator fun get(
        x: Int,
        y: Int,
    ): Int = pixels[y * width + x]
}

/** Samples of one grey pixel along each axis: more would cost time and hardly change the mean. */
internal const val MOST_SAMPLES = 4

/** A picture of [width] by [height] as a grey one whose long side is at most [side]. */
internal inline fun greyOf(
    width: Int,
    height: Int,
    side: Int,
    luma: (x: Int, y: Int) -> Int,
): Grey {
    val long = max(width, height)
    val scale = if (long > side) side.toDouble() / long else 1.0
    val outWidth = max(1, (width * scale).roundToInt())
    val outHeight = max(1, (height * scale).roundToInt())
    val pixels = IntArray(outWidth * outHeight)
    for (y in 0 until outHeight) {
        val top = y * height / outHeight
        val rows = max(1, (y + 1) * height / outHeight - top)
        val down = min(rows, MOST_SAMPLES)
        for (x in 0 until outWidth) {
            val left = x * width / outWidth
            val columns = max(1, (x + 1) * width / outWidth - left)
            val across = min(columns, MOST_SAMPLES)
            var sum = 0
            for (i in 0 until down) {
                for (j in 0 until across) {
                    sum += luma(left + (2 * j + 1) * columns / (2 * across), top + (2 * i + 1) * rows / (2 * down))
                }
            }
            pixels[y * outWidth + x] = (sum + across * down / 2) / (across * down)
        }
    }

    return Grey(outWidth, outHeight, pixels)
}

/** The mean, 0 to 1. */
internal fun brightnessOf(grey: Grey): Double = grey.pixels.sumOf { it.toLong() } / (255.0 * grey.pixels.size)

private const val BLUR_REACH = 4

/**
 * From 0 to 1: the share of the differences between neighbours that a blur of 9 pixels takes away
 * (Crete and others, 2007), along the axis where it takes away less. 0 for one flat colour.
 */
internal fun sharpnessOf(grey: Grey): Double =
    min(
        lostByBlur(grey.width, grey.height) { line, at -> grey[at, line] },
        lostByBlur(grey.height, grey.width) { line, at -> grey[line, at] },
    )

/** Over every line of [length] pixels, the edges repeated beyond them. */
private inline fun lostByBlur(
    length: Int,
    lines: Int,
    pixel: (line: Int, at: Int) -> Int,
): Double {
    var differences = 0L
    var lost = 0L
    for (line in 0 until lines) {
        var before = 0
        for (i in -BLUR_REACH..BLUR_REACH) before += pixel(line, i.coerceIn(0, length - 1))
        for (at in 1 until length) {
            val sum =
                before + pixel(line, min(at + BLUR_REACH, length - 1)) - pixel(line, max(at - BLUR_REACH - 1, 0))
            // Both in ninths, so that no platform rounds.
            val own = 9L * abs(pixel(line, at) - pixel(line, at - 1))
            differences += own
            lost += max(0L, own - abs(sum - before))
            before = sum
        }
    }

    return if (differences == 0L) 0.0 else lost.toDouble() / differences
}

/** Over this short side of the picture, a box is made smaller before its detail is read. */
internal const val DETAIL_SHORT_SIDE = 1440

/** The side of the tiles whose detail is weighed. */
private const val DETAIL_TILE = 32

/** Which pixels of a side go into each of [made] pixels of a smaller one, and by what share. */
internal class Shares(
    val made: Int,
    val from: IntArray,
    val into: IntArray,
    val weight: FloatArray,
)

/** Of a side of [length] pixels made smaller by [factor], as OpenCV's area mean does. A [factor] of 1 copies. */
internal fun sharesOf(
    length: Int,
    factor: Double,
): Shares {
    val scale = 1 / factor
    val made = max(1, round(length * factor).toInt())
    val from = IntArray(length + 2 * made)
    val into = IntArray(from.size)
    val weight = FloatArray(from.size)
    var count = 0

    fun add(
        pixel: Int,
        target: Int,
        share: Double,
    ) {
        from[count] = pixel
        into[count] = target
        weight[count] = share.toFloat()
        count++
    }

    for (target in 0 until made) {
        val start = target * scale
        val end = start + scale
        val cell = min(scale, length - start)
        val last = min(floor(end).toInt(), length - 1)
        val first = min(ceil(start).toInt(), last)
        if (first - start > 1e-3) add(first - 1, target, (first - start) / cell)
        for (whole in first until last) add(whole, target, 1 / cell)
        if (end - last > 1e-3) add(last, target, minOf(end - last, 1.0, cell) / cell)
    }

    return Shares(made, from.copyOf(count), into.copyOf(count), weight.copyOf(count))
}

/**
 * The 90th percentile, between the two nearest, of the variance of the Laplacian in each tile of
 * [grey]. A rest of 16 pixels or less at the right or bottom is left out. Beyond an edge of the
 * picture lies the pixel one inside it.
 */
internal fun detailOf(
    grey: FloatArray,
    width: Int,
    height: Int,
): Double {
    fun inside(
        at: Int,
        length: Int,
    ): Int =
        when {
            length == 1 -> 0
            at < 0 -> 1
            at >= length -> length - 2
            else -> at
        }

    val spreads = mutableListOf<Double>()
    for (top in 0 until max(height - DETAIL_TILE / 2, 1) step DETAIL_TILE) {
        for (left in 0 until max(width - DETAIL_TILE / 2, 1) step DETAIL_TILE) {
            val right = min(left + DETAIL_TILE, width)
            val bottom = min(top + DETAIL_TILE, height)
            var sum = 0.0
            var squares = 0.0
            for (y in top until bottom) {
                val above = inside(y - 1, height) * width
                val below = inside(y + 1, height) * width
                val row = y * width
                for (x in left until right) {
                    val edge =
                        grey[above + x] + grey[below + x] + grey[row + inside(x - 1, width)] +
                            grey[row + inside(x + 1, width)] - 4 * grey[row + x]
                    sum += edge.toDouble()
                    squares += (edge * edge).toDouble()
                }
            }
            val count = ((right - left) * (bottom - top)).toDouble()
            spreads += squares / count - (sum / count) * (sum / count)
        }
    }
    spreads.sort()
    val rank = 0.9 * (spreads.size - 1)
    val below = rank.toInt()
    val above = min(below + 1, spreads.size - 1)

    return spreads[below] + (rank - below) * (spreads[above] - spreads[below])
}

/** The grey picture and its halves, until the long side is small enough to search in. */
internal fun pyramidOf(grey: Grey): List<Grey> {
    val levels = mutableListOf(grey)
    while (max(levels.last().width, levels.last().height) > COARSE_SIDE) levels += halved(levels.last())

    return levels
}

private fun halved(grey: Grey): Grey {
    val width = grey.width / 2
    val height = grey.height / 2
    val pixels = IntArray(width * height)
    for (y in 0 until height) {
        for (x in 0 until width) {
            val sum =
                grey[2 * x, 2 * y] + grey[2 * x + 1, 2 * y] + grey[2 * x, 2 * y + 1] + grey[2 * x + 1, 2 * y + 1]
            pixels[y * width + x] = (sum + 2) / 4
        }
    }

    return Grey(width, height, pixels)
}

/** As `CameraMotion` of Dart. */
internal data class Motion(
    val sideways: Double,
    val up: Double,
    val scale: Double,
    val confidence: Double,
) {
    companion object {
        val NONE = Motion(0.0, 0.0, 1.0, 0.0)
    }
}

private const val COARSE_SIDE = 80
private const val BLOCK = 8
private const val SEARCH = 8

/** A block whose pixels differ from their mean by less, on average, has nothing to follow. */
private const val LEAST_TEXTURE = 3

/** A match whose pixels differ by more, on average, is none. */
private const val MOST_DIFFERENCE = 24
private const val LEAST_INLIERS = 6

private class Moved(
    /** From the middle of the picture. */
    val x: Double,
    val y: Double,
    val dx: Double,
    val dy: Double,
)

/**
 * How the content moved from the picture of [before] to that of [now]: blocks of a grid are
 * followed from the coarsest level down, and one shift and one scale are fitted to them.
 */
internal fun motionBetween(
    before: List<Grey>,
    now: List<Grey>,
): Motion {
    val full = now.first()
    if (before.first().width != full.width || before.first().height != full.height) return Motion.NONE
    if (full.width < 4 * BLOCK || full.height < 4 * BLOCK) return Motion.NONE

    val columns = if (full.width >= full.height) 8 else 6
    val rows = 14 - columns
    val moved = mutableListOf<Moved>()
    for (row in 0 until rows) {
        for (column in 0 until columns) {
            follow(before, now, (column + 0.5) / columns, (row + 0.5) / rows)?.let(moved::add)
        }
    }

    return fit(moved, full.width, full.height, columns * rows)
}

/** The top or left edge of the block around [share] of a side of [length]. */
private fun edge(
    share: Double,
    length: Int,
): Int = ((share * length).roundToInt() - BLOCK / 2).coerceIn(0, length - BLOCK)

private fun difference(
    before: Grey,
    now: Grey,
    x: Int,
    y: Int,
    dx: Int,
    dy: Int,
): Int {
    if (x + dx < 0 || y + dy < 0 || x + dx > now.width - BLOCK || y + dy > now.height - BLOCK) return Int.MAX_VALUE

    var sum = 0
    for (row in 0 until BLOCK) {
        for (column in 0 until BLOCK) sum += abs(before[x + column, y + row] - now[x + dx + column, y + dy + row])
    }

    return sum
}

private fun isFlat(
    grey: Grey,
    x: Int,
    y: Int,
): Boolean {
    var sum = 0
    for (row in 0 until BLOCK) for (column in 0 until BLOCK) sum += grey[x + column, y + row]
    val mean = sum / (BLOCK * BLOCK)
    var spread = 0
    for (row in 0 until BLOCK) for (column in 0 until BLOCK) spread += abs(grey[x + column, y + row] - mean)

    return spread < LEAST_TEXTURE * BLOCK * BLOCK
}

private fun follow(
    before: List<Grey>,
    now: List<Grey>,
    shareX: Double,
    shareY: Double,
): Moved? {
    var dx = 0
    var dy = 0
    var best = Int.MAX_VALUE
    var x = 0
    var y = 0
    for (level in before.indices.reversed()) {
        val old = before[level]
        x = edge(shareX, old.width)
        y = edge(shareY, old.height)
        val isCoarsest = level == before.lastIndex
        if (isCoarsest && isFlat(old, x, y)) return null

        val reach = if (isCoarsest) SEARCH else 1
        val aroundX = dx * 2
        val aroundY = dy * 2
        best = Int.MAX_VALUE
        for (tryY in aroundY - reach..aroundY + reach) {
            for (tryX in aroundX - reach..aroundX + reach) {
                val found = difference(old, now[level], x, y, tryX, tryY)
                // Of two that fit as well, the smaller move.
                val isNearer = tryX * tryX + tryY * tryY < dx * dx + dy * dy
                if (found < best || (found == best && found != Int.MAX_VALUE && isNearer)) {
                    best = found
                    dx = tryX
                    dy = tryY
                }
            }
        }
        if (best == Int.MAX_VALUE) return null
    }
    if (best > MOST_DIFFERENCE * BLOCK * BLOCK) return null

    val old = before.first()
    val new = now.first()
    val partX = between(difference(old, new, x, y, dx - 1, dy), best, difference(old, new, x, y, dx + 1, dy))
    val partY = between(difference(old, new, x, y, dx, dy - 1), best, difference(old, new, x, y, dx, dy + 1))

    return Moved(x + BLOCK / 2 - old.width / 2.0, y + BLOCK / 2 - old.height / 2.0, dx + partX, dy + partY)
}

/** Where between its neighbours the best match lies, from the parabola through the three. */
private fun between(
    less: Int,
    best: Int,
    more: Int,
): Double {
    if (less == Int.MAX_VALUE || more == Int.MAX_VALUE) return 0.0
    val bend = less.toDouble() - 2.0 * best + more

    return if (bend <= 0) 0.0 else ((less - more) / (2 * bend)).coerceIn(-0.5, 0.5)
}

private fun median(values: List<Double>): Double = values.sorted()[values.size / 2]

private fun fit(
    moved: List<Moved>,
    width: Int,
    height: Int,
    blocks: Int,
): Motion {
    if (moved.size < LEAST_INLIERS) return Motion.NONE

    val pixel = max(1.0, max(width, height) / 160.0)
    var shiftX = median(moved.map { it.dx })
    var shiftY = median(moved.map { it.dy })
    var growth = 0.0
    val agree = { limit: Double ->
        moved.filter { hypot(it.dx - shiftX - growth * it.x, it.dy - shiftY - growth * it.y) <= limit * pixel }
    }
    // The limit narrows, so that what moves by itself drops out step by step.
    for (limit in doubleArrayOf(8.0, 4.0, 2.0, 1.0)) {
        val inliers = agree(limit)
        if (inliers.size < LEAST_INLIERS) return Motion.NONE

        val meanX = inliers.sumOf { it.x } / inliers.size
        val meanY = inliers.sumOf { it.y } / inliers.size
        val meanDx = inliers.sumOf { it.dx } / inliers.size
        val meanDy = inliers.sumOf { it.dy } / inliers.size
        val spread = inliers.sumOf { (it.x - meanX) * (it.x - meanX) + (it.y - meanY) * (it.y - meanY) }
        val joint = inliers.sumOf { (it.x - meanX) * (it.dx - meanDx) + (it.y - meanY) * (it.dy - meanDy) }
        growth = if (spread > 0) joint / spread else 0.0
        shiftX = meanDx - growth * meanX
        shiftY = meanDy - growth * meanY
    }
    val inliers = agree(1.0)
    if (inliers.size < LEAST_INLIERS) return Motion.NONE

    return Motion(shiftX / width, -shiftY / height, 1 + growth, inliers.size.toDouble() / blocks)
}

/**
 * The earth's pull in the axes of the upright picture (right, down, into it). [x], [y] and [z]
 * point down in the device's own axes (right, up, out of the screen). [quarterTurns] is what the
 * picture's top is turned from the device's: 1 where the device's right edge is up.
 */
internal fun pictureGravity(
    x: Double,
    y: Double,
    z: Double,
    quarterTurns: Int,
    isFront: Boolean,
): DoubleArray? {
    val length = sqrt(x * x + y * y + z * z)
    if (length == 0.0) return null

    val (upX, upY) =
        when (quarterTurns.mod(4)) {
            0 -> 0.0 to 1.0
            1 -> 1.0 to 0.0
            2 -> 0.0 to -1.0
            else -> -1.0 to 0.0
        }
    // A front camera looks the other way, so its right is the device's left.
    val side = if (isFront) -1.0 else 1.0
    val right = side * (x * upY - y * upX)
    val down = -(x * upX + y * upY)
    val ahead = -side * z

    return doubleArrayOf(right / length, down / length, ahead / length)
}

/**
 * The angle across a picture of [width] by [height], in degrees. [angle] is the lens's across
 * the long side of the camera's picture at zoom 1.
 */
internal fun angleAcross(
    angle: Double,
    zoom: Double,
    width: Int,
    height: Int,
): Double {
    val long = tan(Math.toRadians(angle) / 2) / zoom
    val across = if (width >= height) long else long * width / height

    return Math.toDegrees(2 * atan(across))
}
