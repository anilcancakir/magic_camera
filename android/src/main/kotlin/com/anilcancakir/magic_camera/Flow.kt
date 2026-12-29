package com.anilcancakir.magic_camera

import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tan

// Points that are followed from picture to picture and the turning of the device beside them, without
// Android. Flow.swift has the same arithmetic and constants, and both are tested on the same made
// scenes. Arithmetic on pixels is in whole numbers, and the loops over them allocate nothing.

/** The points of one picture, the oldest first. */
internal class FlowFound(
    val numbers: IntArray,
    /** x and y of each, parts of the picture. */
    val points: FloatArray,
) {
    /** Points of a frame that shows only [area] of the picture, as places of the picture. */
    fun within(area: Box): FlowFound =
        FlowFound(
            numbers,
            FloatArray(points.size) {
                if (it % 2 == 0) {
                    (area.left + points[it] * area.width).toFloat()
                } else {
                    (area.top + points[it] * area.height).toFloat()
                }
            },
        )
}

/**
 * Hands out the numbers of points. One for the process, so that a detector that is replaced within a
 * session does not use a number again.
 */
internal object FlowNumbers {
    private val next = AtomicInteger()

    /** The first of [count] numbers in a row that no other point gets. */
    fun take(count: Int): Int = next.getAndAdd(count)
}

/** The side of the patch around a point that is compared. */
private const val WINDOW = 15

/** The parts that a place between two pixels is counted in, as bits. */
private const val WEIGHT_BITS = 14

/** The bits kept of a grey between two pixels. */
private const val GREY_BITS = 5

/** The pixels kept beyond each edge of a [FlowLevel]. */
private const val PAD = 20

/** How far the corner of a patch may lie beyond the right and the lower edge: Swift reads rows of 16. */
private const val CORNER_REACH = PAD - 16 - 1

/**
 * One size of a picture, with its steps of grey across and down (3, 10, 3, that is 32 for a step of
 * one grey a pixel). The pixels go on beyond the edges as in a mirror, for patches that hang over, and
 * the steps there are 0, so that those pixels have no say.
 */
private class FlowLevel(
    val width: Int,
    val height: Int,
) {
    val stride = width + 2 * PAD

    /** The place of the first pixel in the arrays below. */
    val origin = PAD * stride + PAD

    val pixels = ShortArray(stride * (height + 2 * PAD))
    val across = ShortArray(pixels.size)
    val down = ShortArray(pixels.size)

    private val row = IntArray(2 * width + 3)

    fun fill(bytes: ByteArray) {
        for (y in 0 until height) {
            val from = y * width
            val to = origin + y * stride
            for (x in 0 until width) pixels[to + x] = (bytes[from + x].toInt() and 0xFF).toShort()
        }
        finish()
    }

    /** Every second pixel of [large], blurred before with 1, 4, 6, 4, 1. */
    fun fill(large: FlowLevel) {
        val from = large.pixels
        val step = large.stride
        for (y in 0 until height) {
            val middle = large.origin + 2 * y * step - 2
            for (x in row.indices) {
                val at = middle + x
                row[x] = from[at - 2 * step] + from[at + 2 * step] + 4 * (from[at - step] + from[at + step]) +
                    6 * from[at]
            }
            val to = origin + y * stride
            for (x in 0 until width) {
                val at = 2 * x
                val sum = row[at] + row[at + 4] + 4 * (row[at + 1] + row[at + 3]) + 6 * row[at + 2]
                pixels[to + x] = (sum + 128 shr 8).toShort()
            }
        }
        finish()
    }

    private fun finish() {
        // 1. The mirror beyond the edges.
        for (y in 0 until height) {
            val first = origin + y * stride
            val last = first + width - 1
            for (x in 1..PAD) {
                pixels[first - x] = pixels[first + x]
                pixels[last + x] = pixels[last - x]
            }
        }
        val top = origin - PAD
        val bottom = top + (height - 1) * stride
        for (y in 1..PAD) {
            pixels.copyInto(pixels, top - y * stride, top + y * stride, top + (y + 1) * stride)
            pixels.copyInto(pixels, bottom + y * stride, bottom - y * stride, bottom - (y - 1) * stride)
        }

        // 2. The steps, which need it.
        for (y in 0 until height) {
            val here = origin + y * stride
            for (at in here until here + width) {
                val topLeft = pixels[at - stride - 1]
                val topRight = pixels[at - stride + 1]
                val lowLeft = pixels[at + stride - 1]
                val lowRight = pixels[at + stride + 1]
                across[at] =
                    (3 * (topRight - topLeft + lowRight - lowLeft) + 10 * (pixels[at + 1] - pixels[at - 1])).toShort()
                down[at] =
                    (3 * (lowLeft - topLeft + lowRight - topRight) + 10 * (pixels[at + stride] - pixels[at - stride]))
                        .toShort()
            }
        }
    }
}

/** Halvings below the full size: a step of 25 pixels is one of 3 in the last. */
private const val HALVINGS = 3

/** A picture and its halves. */
private class FlowPyramid(
    width: Int,
    height: Int,
) {
    val levels: Array<FlowLevel>

    init {
        val made = mutableListOf(FlowLevel(width, height))
        // The mirror needs more pixels than it is wide.
        while (made.size <= HALVINGS && min(made.last().width, made.last().height) > 2 * PAD + 2) {
            made += FlowLevel((made.last().width + 1) / 2, (made.last().height + 1) / 2)
        }
        levels = made.toTypedArray()
    }

    fun fill(bytes: ByteArray) {
        levels[0].fill(bytes)
        for (at in 1 until levels.size) levels[at].fill(levels[at - 1])
    }
}

/** How the four pixels around a place share it. Set anew for each place, as it is one of thousands. */
private class FlowWeights {
    private var topLeft = 0
    private var topRight = 0
    private var lowLeft = 0
    private var lowRight = 0

    /** [x] and [y] are the parts of a pixel, 0 to 1. */
    fun set(
        x: Float,
        y: Float,
    ) {
        val one = (1 shl WEIGHT_BITS).toFloat()
        topLeft = ((1 - x) * (1 - y) * one).roundToInt()
        topRight = (x * (1 - y) * one).roundToInt()
        lowLeft = ((1 - x) * y * one).roundToInt()
        lowRight = (1 shl WEIGHT_BITS) - topLeft - topRight - lowLeft
    }

    /**
     * Hands [take] every number of the patch at [corner] of [from], read between its pixels and with
     * [shift] bits taken off, and its place in the patch.
     */
    inline fun read(
        from: ShortArray,
        corner: Int,
        stride: Int,
        shift: Int,
        take: (at: Int, value: Int) -> Unit,
    ) {
        val topLeft = topLeft
        val topRight = topRight
        val lowLeft = lowLeft
        val lowRight = lowRight
        val half = 1 shl shift - 1
        for (y in 0 until WINDOW) {
            val top = corner + y * stride
            val low = top + stride
            val out = y * WINDOW - 1
            var aboveLeft = from[top].toInt()
            var belowLeft = from[low].toInt()
            for (x in 1..WINDOW) {
                val aboveRight = from[top + x].toInt()
                val belowRight = from[low + x].toInt()
                val sum = aboveLeft * topLeft + aboveRight * topRight + belowLeft * lowLeft + belowRight * lowRight
                take(out + x, sum + half shr shift)
                aboveLeft = aboveRight
                belowLeft = belowRight
            }
        }
    }
}

/**
 * Finds the patch around a place of one picture in another (Lucas and Kanade, from the smallest size
 * up). What [find] found stays in [x], [y] and [difference] until its next call.
 */
private class FlowSearch {
    private val patch = IntArray(WINDOW * WINDOW)
    private val across = IntArray(WINDOW * WINDOW)
    private val down = IntArray(WINDOW * WINDOW)
    private val weights = FlowWeights()

    /** What [read] and [mismatch] answer: sums over the patch. */
    private var xx = 0.0
    private var xy = 0.0
    private var yy = 0.0
    private var byX = 0.0
    private var byY = 0.0

    var x = 0f
        private set
    var y = 0f
        private set

    /** Mean difference of the patches, in greys. */
    var difference = 0f
        private set

    /**
     * Looks in [new] for the patch around a place of [old], from a place near it on. False when it has
     * nothing to hold on to or left the picture. Places are pixels of the full size, 0 the middle of the
     * first.
     */
    fun find(
        placeX: Float,
        placeY: Float,
        old: FlowPyramid,
        new: FlowPyramid,
        nearX: Float,
        nearY: Float,
    ): Boolean {
        val half = (WINDOW / 2).toFloat()
        val last = old.levels.size - 1
        x = nearX / (1 shl last)
        y = nearY / (1 shl last)

        for (at in last downTo 0) {
            if (at < last) {
                x *= 2
                y *= 2
            }
            val to = new.levels[at]

            // 1. The patch and how its grey changes, once for all steps.
            read(old.levels[at], placeX / (1 shl at) - half, placeY / (1 shl at) - half)
            val least = (xx + yy - sqrt((xx - yy) * (xx - yy) + 4 * xy * xy)) / 2
            if (least < LEAST_CHANGE) {
                if (at == 0) return false
                continue
            }
            val area = 1 / (xx * yy - xy * xy)

            // 2. Steps towards the place where both agree. The first has none before it.
            var beforeX = Float.NaN
            var beforeY = Float.NaN
            for (step in 0 until MOST_STEPS) {
                if (!mismatch(to, x - half, y - half)) {
                    if (at == 0) return false
                    break
                }
                val stepX = ((xy * byY - yy * byX) * area).toFloat()
                val stepY = ((xy * byX - xx * byY) * area).toFloat()
                x += stepX
                y += stepY
                if (stepX * stepX + stepY * stepY <= LEAST_STEP) break
                // It goes to and fro between two places: the middle.
                if (abs(stepX + beforeX) < 0.01f && abs(stepY + beforeY) < 0.01f) {
                    x -= stepX / 2
                    y -= stepY / 2
                    break
                }
                beforeX = stepX
                beforeY = stepY
            }
        }

        return compare(new.levels[0], x - half, y - half)
    }

    /** The place in the arrays of the patch whose top left is there, -1 out of reach. Sets [weights]. */
    private fun corner(
        level: FlowLevel,
        left: Float,
        top: Float,
    ): Int {
        val x = floor(left)
        val y = floor(top)
        // Written so that no number at all is out of reach too.
        val isInReach =
            x >= -WINDOW && y >= -WINDOW && x < level.width + CORNER_REACH && y < level.height + CORNER_REACH
        if (!isInReach) return -1

        weights.set(left - x, top - y)

        return level.origin + y.toInt() * level.stride + x.toInt()
    }

    /** Reads the patch, and sums the squares and the products of its changes. */
    private fun read(
        level: FlowLevel,
        left: Float,
        top: Float,
    ) {
        val corner = corner(level, left, top)
        val patch = patch
        val across = across
        val down = down
        weights.read(level.pixels, corner, level.stride, WEIGHT_BITS - GREY_BITS) { at, value -> patch[at] = value }
        weights.read(level.across, corner, level.stride, WEIGHT_BITS) { at, value -> across[at] = value }
        var sumXX = 0L
        var sumXY = 0L
        var sumYY = 0L
        weights.read(level.down, corner, level.stride, WEIGHT_BITS) { at, value ->
            val stepAcross = across[at]
            down[at] = value
            sumXX += stepAcross * stepAcross
            sumXY += stepAcross * value
            sumYY += value * value
        }
        xx = sumXX.toDouble()
        xy = sumXY.toDouble()
        yy = sumYY.toDouble()
    }

    /** What [level] differs from the patch, weighed with the patch's changes. False out of reach. */
    private fun mismatch(
        level: FlowLevel,
        left: Float,
        top: Float,
    ): Boolean {
        val corner = corner(level, left, top)
        if (corner < 0) return false

        val patch = patch
        val across = across
        val down = down
        var sumX = 0L
        var sumY = 0L
        weights.read(level.pixels, corner, level.stride, WEIGHT_BITS - GREY_BITS) { at, value ->
            val off = value - patch[at]
            sumX += off * across[at]
            sumY += off * down[at]
        }
        byX = sumX.toDouble()
        byY = sumY.toDouble()

        return true
    }

    private fun compare(
        level: FlowLevel,
        left: Float,
        top: Float,
    ): Boolean {
        val corner = corner(level, left, top)
        if (corner < 0) return false

        var sum = 0
        weights.read(level.pixels, corner, level.stride, WEIGHT_BITS - GREY_BITS) { at, value ->
            sum += abs(value - patch[at])
        }
        difference = sum.toFloat() / (WINDOW * WINDOW * (1 shl GREY_BITS))

        return true
    }

    private companion object {
        const val MOST_STEPS = 12

        /** Squared, in pixels: a smaller step ends the search. */
        const val LEAST_STEP = 0.03f * 0.03f

        /**
         * A patch whose grey changes less than this along one of its axes can not be placed. In steps
         * of [FlowLevel], squared, over the patch.
         */
        const val LEAST_CHANGE = 1e-4 * (1 shl 20) * (WINDOW * WINDOW)
    }
}

/**
 * Finds the corners of one cell: where the grey changes along both axes. [find] looks at a cell, and
 * [next] then puts one after the other into [x] and [y].
 */
private class FlowCorners {
    private val sumsXX = IntArray(WIDE)
    private val sumsXY = IntArray(WIDE)
    private val sumsYY = IntArray(WIDE)
    private val strengths = FloatArray(SIDE * SIDE)

    private val foundStrengths = FloatArray(FlowTracker.CELL * FlowTracker.CELL)
    private val foundX = IntArray(foundStrengths.size)
    private val foundY = IntArray(foundStrengths.size)
    private var count = 0

    var x = 0
        private set
    var y = 0
        private set

    /** Looks at the cell whose top left pixel is [left] and [top]. */
    fun find(
        level: FlowLevel,
        left: Int,
        top: Int,
    ) {
        count = 0
        val firstX = max(left, BORDER)
        val firstY = max(top, BORDER)
        val width = min(left + FlowTracker.CELL, level.width - BORDER) - firstX
        val height = min(top + FlowTracker.CELL, level.height - BORDER) - firstY
        if (width <= 0 || height <= 0) return

        // 1. The strength of every pixel, from sums that move down with the rows.
        sumsXX.fill(0)
        sumsXY.fill(0)
        sumsYY.fill(0)
        val columns = width + 2 + 2 * REACH
        val corner = level.origin + (firstY - 1 - REACH) * level.stride + firstX - 1 - REACH
        for (y in 0 until 2 * REACH) add(level, corner + y * level.stride, columns, 1)
        for (y in 0 until height + 2) {
            add(level, corner + (y + 2 * REACH) * level.stride, columns, 1)
            rate(y * SIDE, width + 2)
            add(level, corner + y * level.stride, columns, -1)
        }

        // 2. Those that no neighbour is stronger than.
        for (y in 1..height) {
            for (x in 1..width) {
                val here = y * SIDE + x
                val strength = strengths[here]
                if (strength <= LEAST || !isHighest(here, strength)) continue

                foundStrengths[count] = strength
                foundX[count] = firstX + x - 1
                foundY[count] = firstY + y - 1
                count++
            }
        }
    }

    /** Goes to the strongest one that it was not at yet, false when there is none. */
    fun next(): Boolean {
        var best = -1
        for (at in 0 until count) {
            if (foundStrengths[at] > (if (best < 0) 0f else foundStrengths[best])) best = at
        }
        if (best < 0) return false

        x = foundX[best]
        y = foundY[best]
        foundStrengths[best] = 0f

        return true
    }

    private fun isHighest(
        here: Int,
        strength: Float,
    ): Boolean {
        for (row in here - SIDE..here + SIDE step SIDE) {
            if (max(strengths[row], max(strengths[row - 1], strengths[row + 1])) > strength) return false
        }

        return true
    }

    private fun add(
        level: FlowLevel,
        first: Int,
        columns: Int,
        sign: Int,
    ) {
        val across = level.across
        val down = level.down
        for (x in 0 until columns) {
            val stepAcross = across[first + x].toInt()
            val stepDown = down[first + x].toInt()
            sumsXX[x] += sign * stepAcross * stepAcross
            sumsXY[x] += sign * stepAcross * stepDown
            sumsYY[x] += sign * stepDown * stepDown
        }
    }

    /** The smaller eigenvalue of the changes around each pixel of a row. */
    private fun rate(
        out: Int,
        count: Int,
    ) {
        for (x in 0 until count) {
            val xx = square(sumsXX, x) / 2
            val xy = square(sumsXY, x)
            val yy = square(sumsYY, x) / 2
            strengths[out + x] = xx + yy - sqrt((xx - yy) * (xx - yy) + xy * xy)
        }
    }

    private fun square(
        sums: IntArray,
        x: Int,
    ): Float = (sums[x] + sums[x + 1] + sums[x + 2] + sums[x + 3] + sums[x + 4]).toFloat()

    private companion object {
        /**
         * The smaller of the two changes over 5 by 5 pixels, in steps of [FlowLevel], squared: 5 greys
         * over two pixels.
         */
        const val LEAST = 166_464f

        /** Half of the square that a corner is judged by. */
        const val REACH = 2

        /** No corner nearer the edge of the picture. */
        const val BORDER = 4

        /** A cell with a pixel around it, to tell the highest from its neighbours. */
        const val SIDE = FlowTracker.CELL + 2
        const val WIDE = SIDE + 2 * REACH
    }
}

/** The places in the cells of a picture, at most [FlowTracker.MOST_IN_CELL] in each. */
private class FlowCells(
    width: Int,
    height: Int,
) {
    val columns = (width + FlowTracker.CELL - 1) / FlowTracker.CELL
    val rows = (height + FlowTracker.CELL - 1) / FlowTracker.CELL
    val most = columns * rows * FlowTracker.MOST_IN_CELL

    private val counts = IntArray(columns * rows)
    private val xs = FloatArray(most)
    private val ys = FloatArray(most)

    fun clear() = counts.fill(0)

    fun isFull(cell: Int): Boolean = counts[cell] == FlowTracker.MOST_IN_CELL

    fun add(
        cell: Int,
        x: Float,
        y: Float,
    ) {
        val at = cell * FlowTracker.MOST_IN_CELL + counts[cell]++
        xs[at] = x
        ys[at] = y
    }

    /** Whether no other point is near. A cell is wider than that, so its neighbours are all to ask. */
    fun isFree(
        x: Float,
        y: Float,
        column: Int,
        row: Int,
    ): Boolean {
        for (nearRow in max(row - 1, 0)..min(row + 1, rows - 1)) {
            for (nearColumn in max(column - 1, 0)..min(column + 1, columns - 1)) {
                val cell = nearRow * columns + nearColumn
                val first = cell * FlowTracker.MOST_IN_CELL
                for (at in first until first + counts[cell]) {
                    val byX = xs[at] - x
                    val byY = ys[at] - y
                    if (byX * byX + byY * byY < LEAST_DISTANCE * LEAST_DISTANCE) return false
                }
            }
        }

        return true
    }

    private companion object {
        /** Between a new corner and any other point: half of the patch. */
        const val LEAST_DISTANCE = 8f
    }
}

/** Follows the corners of one picture into the next. Used by one thread at a time. */
internal class FlowTracker {
    private val search = FlowSearch()
    private val corners = FlowCorners()

    /** The one of the last picture, and the one that is filled next. */
    private var before: FlowPyramid? = null
    private var spare: FlowPyramid? = null
    private var cells = FlowCells(0, 0)

    /** Whether [before] holds a picture that the points belong to. */
    private var goesOn = false

    /** The first [count] of each are the points, by number. */
    private var numbers = IntArray(0)
    private var xs = FloatArray(0)
    private var ys = FloatArray(0)
    private var count = 0

    /** The next picture has nothing to do with the last one. */
    fun restart() {
        goesOn = false
        count = 0
    }

    /** The points of the next picture, in grey, row by row. */
    fun follow(
        bytes: ByteArray,
        width: Int,
        height: Int,
    ): FlowFound {
        // 1. Both pictures keep their sizes and steps: the one before was the new one a picture ago.
        val size = before?.levels?.get(0)
        if (size?.width != width || size.height != height) resize(width, height)
        val old = before!!
        val new = spare!!
        new.fill(bytes)

        // 2. Where the points went. The oldest stay where they crowd: they come first.
        cells.clear()
        if (goesOn) goOn(old, new)

        // 3. New ones where there is room.
        val kept = count
        fill(new.levels[0])
        val first = FlowNumbers.take(count - kept)
        for (at in kept until count) numbers[at] = first + at - kept

        before = new
        spare = old
        goesOn = true

        return FlowFound(
            numbers.copyOf(count),
            // The middle of the first pixel is half a pixel into the picture.
            FloatArray(2 * count) {
                if (it % 2 == 0) (xs[it / 2] + 0.5f) / width else (ys[it / 2] + 0.5f) / height
            },
        )
    }

    private fun resize(
        width: Int,
        height: Int,
    ) {
        restart()
        before = FlowPyramid(width, height)
        spare = FlowPyramid(width, height)
        cells = FlowCells(width, height)
        numbers = IntArray(cells.most)
        xs = FloatArray(cells.most)
        ys = FloatArray(cells.most)
    }

    /** Moves the points into [new], and closes the gaps of those that are gone. */
    private fun goOn(
        old: FlowPyramid,
        new: FlowPyramid,
    ) {
        val moved = count
        count = 0
        for (at in 0 until moved) {
            val fromX = xs[at]
            val fromY = ys[at]
            if (!search.find(fromX, fromY, old, new, fromX, fromY) || search.difference > MOST_DIFFERENCE) continue

            val x = search.x
            val y = search.y
            if (!isInside(x, y, new.levels[0]) || !search.find(x, y, new, old, fromX, fromY)) continue

            val offX = search.x - fromX
            val offY = search.y - fromY
            val cell = y.toInt() / CELL * cells.columns + x.toInt() / CELL
            if (offX * offX + offY * offY > MOST_BACK * MOST_BACK || cells.isFull(cell)) continue

            cells.add(cell, x, y)
            add(numbers[at], x, y)
        }
    }

    private fun isInside(
        x: Float,
        y: Float,
        level: FlowLevel,
    ): Boolean = x > 2 && y > 2 && x < level.width - 3 && y < level.height - 3

    /** Fills the cells up with corners, whose numbers are still to come. */
    private fun fill(level: FlowLevel) {
        for (row in 0 until cells.rows) {
            for (column in 0 until cells.columns) {
                val cell = row * cells.columns + column
                if (cells.isFull(cell)) continue

                corners.find(level, column * CELL, row * CELL)
                while (!cells.isFull(cell) && corners.next()) {
                    val x = corners.x.toFloat()
                    val y = corners.y.toFloat()
                    if (!cells.isFree(x, y, column, row)) continue

                    cells.add(cell, x, y)
                    add(0, x, y)
                }
            }
        }
    }

    private fun add(
        number: Int,
        x: Float,
        y: Float,
    ) {
        numbers[count] = number
        xs[count] = x
        ys[count] = y
        count++
    }

    companion object {
        /** The short side of the grey picture that it is made for. */
        const val SIDE = 360

        /** The side of a cell, in which at most [MOST_IN_CELL] points live. */
        const val CELL = 30
        const val MOST_IN_CELL = 2

        /** A point that comes back further away than this was not the same. */
        private const val MOST_BACK = 0.7f

        /** Mean difference of two patches, in greys, over which something else lies there now. */
        private const val MOST_DIFFERENCE = 22f
    }
}

// ---------------------------------------------------------------------------
// The camera's frames
// ---------------------------------------------------------------------------

/** An upright picture in grey, one byte a pixel. */
internal class GreyCopy(
    val width: Int,
    val height: Int,
    val pixels: ByteArray,
)

/**
 * [crop] of the brightness [luma], turned clockwise by [quarterTurns], with a short side of at most
 * [FlowTracker.SIDE]. Each pixel is the mean of just the area it covers, so that no place moves where
 * the size does not divide. [reused] holds it when it has the size.
 */
internal fun greyCopy(
    luma: Plane,
    crop: PixelBox,
    quarterTurns: Int,
    reused: ByteArray,
): GreyCopy {
    val scale = min(FlowTracker.SIDE.toDouble() / min(crop.width, crop.height), 1.0)
    val across = (crop.width * scale).roundToInt()
    val down = (crop.height * scale).roundToInt()
    val out = if (reused.size == across * down) reused else ByteArray(across * down)

    // 1. Where the first pixel goes, and the steps to the next one across and down.
    val turns = quarterTurns.mod(4)
    val isOnItsSide = turns % 2 == 1
    val width = if (isOnItsSide) down else across
    val right = intArrayOf(1, width, -1, -width)[turns]
    val below = intArrayOf(width, -1, -width, 1)[turns]
    val first = (if (right < 0) (across - 1) * -right else 0) + if (below < 0) (down - 1) * -below else 0

    // 2. Whole rows at once: a read of every single byte of a direct buffer is slow. Lengths are
    // counted so that a large pixel is as long as the small side, and all weights are whole.
    val buffer = luma.buffer.duplicate()
    val row = ByteArray(crop.width)
    val sums = IntArray(crop.width)
    val area = crop.width.toLong() * crop.height
    for (y in 0 until down) {
        sums.fill(0)
        val top = y * crop.height
        val bottom = top + crop.height
        for (from in top / down..(bottom - 1) / down) {
            buffer.position((crop.top + from) * luma.rowStride + crop.left)
            buffer.get(row)
            val weight = min(bottom, (from + 1) * down) - max(top, from * down)
            for (x in sums.indices) sums[x] += (row[x].toInt() and 0xFF) * weight
        }
        for (x in 0 until across) {
            out[first + y * below + x * right] = ((sumOf(sums, x, across) + area / 2) / area).toByte()
        }
    }

    return GreyCopy(width, if (isOnItsSide) across else down, out)
}

/** What pixel [x] covers of [row] when that is made [across] pixels long. */
private fun sumOf(
    row: IntArray,
    x: Int,
    across: Int,
): Long {
    val left = x * row.size
    val right = left + row.size
    val begin = left / across
    val last = (right - 1) / across
    var sum = 0L
    for (at in begin..last) sum += row[at]

    // Less what the first and the last lie outside.
    return sum * across - (left - begin * across).toLong() * row[begin] -
        ((last + 1) * across - right).toLong() * row[last]
}

/**
 * Follows the points of one frame after the other. [take] and [follow] go in turns, and may be on two
 * threads when the one is over before the other begins.
 */
internal class FlowAnalyser {
    private val tracker = FlowTracker()

    private var copy = GreyCopy(0, 0, ByteArray(0))

    /** The turns of the frame in [copy], and of the one before. */
    private var turns = 0
    private var lastTurns: Int? = null

    /** Copies what [follow] needs, after which the frame may go. */
    fun take(
        luma: Plane,
        crop: PixelBox,
        quarterTurns: Int,
    ) {
        copy = greyCopy(luma, crop, quarterTurns, copy.pixels)
        turns = quarterTurns
    }

    /** The points of the frame that was taken. All are new when the camera turned: none is where it was. */
    fun follow(): FlowFound {
        if (turns != lastTurns) tracker.restart()
        lastTurns = turns

        return tracker.follow(copy.pixels, copy.width, copy.height)
    }
}

// ---------------------------------------------------------------------------
// The turning of the device
// ---------------------------------------------------------------------------

/** How fast the device turned at one moment, in rad/s about its own axes (right, up, out of the screen). */
internal class Turning(
    /** Nanoseconds on the sensor's clock, which counts from the boot. */
    val at: Long,
    val x: Float,
    val y: Float,
    val z: Float,
)

/** The last turnings. The sensor writes from its own thread. */
internal class TurnLog {
    private val samples = ArrayDeque<Turning>()

    @Synchronized
    fun add(turning: Turning) {
        samples.addLast(turning)
        if (samples.size > MOST) samples.removeFirst()
    }

    /** Those later than [time], all without one. */
    @Synchronized
    fun after(time: Long?): List<Turning> = samples.filter { time == null || it.at > time }

    companion object {
        /** Ten seconds of them, for a reader that is late. */
        const val MOST = 1000
    }
}

/**
 * Whether a picture [taken] a moment ago is on the clock that counts the time asleep, which says [now]
 * and is [asleepNanos] ahead of the other one. Some phones name the wrong one, so [says] decides only
 * while the two are too near to tell apart.
 */
internal fun countsSleep(
    taken: Long,
    now: Long,
    asleepNanos: Long,
    says: Boolean,
): Boolean = if (asleepNanos < 1_000_000_000) says else abs(now - taken) < abs(now - asleepNanos - taken)

/**
 * [samples] in rows of 4 as the channel carries them: ms on the clock of the pictures, then rad/s about
 * the axes of the upright picture. [asleepNanos] is what the sensor's clock is ahead of theirs.
 */
internal fun turnRows(
    samples: List<Turning>,
    asleepNanos: Long,
    quarterTurns: Int,
    isFront: Boolean,
): DoubleArray {
    val rows = DoubleArray(4 * samples.size)
    samples.forEachIndexed { i, sample ->
        rows[4 * i] = (sample.at - asleepNanos) / 1e6
        pictureTurning(sample.x.toDouble(), sample.y.toDouble(), sample.z.toDouble(), quarterTurns, isFront)
            .copyInto(rows, 4 * i + 1)
    }

    return rows
}

/**
 * The rate of a turning about the axes of the upright picture (right, down, into it), all as in
 * [pictureGravity]. Both systems of axes are right handed, so a turning goes over as a direction does.
 */
internal fun pictureTurning(
    x: Double,
    y: Double,
    z: Double,
    quarterTurns: Int,
    isFront: Boolean,
): DoubleArray {
    val rate = sqrt(x * x + y * y + z * z)
    val axis = pictureGravity(x, y, z, quarterTurns, isFront) ?: return DoubleArray(3)

    return DoubleArray(3) { axis[it] * rate }
}

/**
 * The focal length as a part of the picture's width and of its height. [angle] is the one across the
 * picture, in degrees.
 */
internal fun pictureFocal(
    angle: Double,
    width: Int,
    height: Int,
): DoubleArray {
    val across = 0.5 / tan(Math.toRadians(angle) / 2)

    return doubleArrayOf(across, across * width / height)
}
