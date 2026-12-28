package com.anilcancakir.magic_camera

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

// Which corners of one picture are which of another. Linking.swift does the same.

/** A corner of the first picture and one of the second that look alike. */
internal data class Match(
    val from: Int,
    val to: Int,
)

/** One match, around the middle of the picture and in halves of its long side. */
internal class Point(
    val x: Double,
    val y: Double,
    val u: Double,
    val v: Double,
)

internal object Linking {
    /** The best has to differ from the corner by less than this share of what the second does. */
    private const val RATIO = 0.78

    private const val LEAST_FEATURES = 12
    private const val SURFACES = 3
    private const val LEAST_LEFT = 10
    private const val LEAST_AGREEING = 10
    private const val LEAST_SHARE = 0.15

    /** In pixels of the grey copy. */
    private const val REACH = 5.0

    private const val MOST_TRIES = 1000
    const val MOST_POINTS = 200

    /** For each of the first [queries] corners of [a], its match among the first [trains] of [b]. */
    fun matches(
        a: Features,
        b: Features,
        queries: Int = Int.MAX_VALUE,
        trains: Int = Int.MAX_VALUE,
    ): List<Match> {
        val from = min(a.count, queries)
        val to = min(b.count, trains)
        if (from == 0 || to < 2) return emptyList()

        val found = ArrayList<Match>()
        val own = a.words
        val other = b.words
        for (i in 0 until from) {
            val first = own[4 * i]
            val second = own[4 * i + 1]
            val third = own[4 * i + 2]
            val fourth = own[4 * i + 3]
            var best = 257
            var next = 257
            var at = 0
            for (j in 0 until to) {
                var distance =
                    java.lang.Long.bitCount(first xor other[4 * j]) +
                        java.lang.Long.bitCount(second xor other[4 * j + 1])
                // Half the bits already say that it is not among the two nearest.
                if (distance >= next) continue
                distance +=
                    java.lang.Long.bitCount(third xor other[4 * j + 2]) +
                    java.lang.Long.bitCount(fourth xor other[4 * j + 3])
                if (distance < best) {
                    next = best
                    best = distance
                    at = j
                } else if (distance < next) {
                    next = distance
                }
            }
            if (best < RATIO * next) found.add(Match(i, at))
        }

        return found
    }

    /**
     * The matches that move as one of up to three flat surfaces does, as x, y in [a] and x, y in
     * [b], at most [most] of them. [width] and [height] are of the grey copies.
     */
    fun link(
        a: Features,
        b: Features,
        width: Double,
        height: Double,
        most: Int = MOST_POINTS,
    ): FloatArray {
        if (min(a.count, b.count) < LEAST_FEATURES) return FloatArray(0)

        val found = matches(a, b)
        var left = IntArray(found.size) { it }
        val isKept = BooleanArray(found.size)
        val random = SeededRandom(1)
        // One scale for both axes, so that a distance stays one.
        val unit = max(width, height) / 2
        val points =
            Array(found.size) { i ->
                val match = found[i]
                Point(
                    (a.x[match.from] * width - width / 2) / unit,
                    (a.y[match.from] * height - height / 2) / unit,
                    (b.x[match.to] * width - width / 2) / unit,
                    (b.y[match.to] * height - height / 2) / unit,
                )
            }

        for (surface in 0 until SURFACES) {
            if (left.size < LEAST_LEFT) break
            // A surface with fewer points than these is not taken, so it is not looked for long.
            val least = max(LEAST_AGREEING, ceil(LEAST_SHARE * left.size).toInt())
            val agreeing =
                Homography.agreeing(points, left, REACH / unit, least, MOST_TRIES, random) ?: break
            if (agreeing.size < LEAST_AGREEING || agreeing.size < LEAST_SHARE * left.size) break

            agreeing.forEach { isKept[it] = true }
            left = left.filter { !isKept[it] }.toIntArray()
        }

        val kept = found.indices.filter { isKept[it] }
        val count = min(kept.size, most)
        val numbers = FloatArray(4 * count)
        // Spread over all of them, not the strongest only.
        for (i in 0 until count) {
            val match = found[kept[i * kept.size / count]]
            numbers[4 * i] = a.x[match.from]
            numbers[4 * i + 1] = a.y[match.from]
            numbers[4 * i + 2] = b.x[match.to]
            numbers[4 * i + 3] = b.y[match.to]
        }

        return numbers
    }
}

/** A flat surface seen from two places: u = (a x + b y + c) / (g x + h y + 1) and alike for v. */
internal object Homography {
    /**
     * A surface that holds the wanted points is drawn in far fewer tries than this, but four noisy
     * ones do not always give it, so no search ends before.
     */
    private const val FEWEST_TRIES = 100

    /**
     * The points that agree with the best surface found by RANSAC, null without one. It gives up
     * once a surface with [least] points would have been drawn.
     */
    fun agreeing(
        points: Array<Point>,
        among: IntArray,
        reach: Double,
        least: Int,
        tries: Int,
        random: SeededRandom,
    ): IntArray? {
        if (among.size < 4) return null

        // Kept over the tries, so that one costs no memory: 8 rows of 9, and the surface.
        val system = DoubleArray(72)
        val surface = DoubleArray(8)
        val sample = IntArray(4)
        var best = IntArray(0)
        val share = min(1.0, least.toDouble() / among.size)
        val longest = if (share < 1) max(min(tries, FEWEST_TRIES), enough(share, tries)) else tries
        var needed = longest
        var attempt = 0
        while (attempt < needed) {
            attempt++
            var drawn = 0
            while (drawn < 4) {
                val one = among[random.next(among.size)]
                var isDrawn = false
                for (i in 0 until drawn) isDrawn = isDrawn || sample[i] == one
                if (!isDrawn) sample[drawn++] = one
            }
            if (!solve(points, sample, system, surface)) continue
            if (!holds(surface, points, among, reach, best.size)) continue

            best = within(surface, points, among, reach)
            val found = best.size.toDouble() / among.size
            if (found >= 1) break
            needed = min(longest, enough(found, tries))
        }

        // Once more from everything that agreed.
        if (best.size < 4 || !solve(points, best, system, surface)) return null
        val refitted = within(surface, points, among, reach)

        return if (refitted.size >= best.size) refitted else best
    }

    /** Tries enough to have drawn four points of [share] of all with 99.5 %. */
    private fun enough(
        share: Double,
        tries: Int,
    ): Int {
        val all = ln(1 - share * share * share * share)

        return if (all < 0) min(tries.toDouble(), ceil(ln(0.005) / all)).toInt() else tries
    }

    private fun fits(
        h: DoubleArray,
        p: Point,
        reach: Double,
    ): Boolean {
        val w = h[6] * p.x + h[7] * p.y + 1
        if (w <= 1e-6) return false
        val du = (h[0] * p.x + h[1] * p.y + h[2]) / w - p.u
        val dv = (h[3] * p.x + h[4] * p.y + h[5]) / w - p.v

        return du * du + dv * dv <= reach * reach
    }

    /** Whether more than [count] points agree, which ends as soon as they can not. */
    private fun holds(
        h: DoubleArray,
        points: Array<Point>,
        among: IntArray,
        reach: Double,
        count: Int,
    ): Boolean {
        var misses = among.size - count
        for (i in among) {
            if (!fits(h, points[i], reach) && --misses <= 0) return false
        }

        return misses > 0
    }

    private fun within(
        h: DoubleArray,
        points: Array<Point>,
        among: IntArray,
        reach: Double,
    ): IntArray {
        val kept = IntArray(among.size)
        var count = 0
        for (i in among) {
            if (fits(h, points[i], reach)) kept[count++] = i
        }

        return kept.copyOf(count)
    }

    /**
     * Least squares over the normal equations of the taken points, exact for four, into [surface].
     * False for none.
     */
    private fun solve(
        points: Array<Point>,
        taken: IntArray,
        system: DoubleArray,
        surface: DoubleArray,
    ): Boolean {
        system.fill(0.0)
        val row = DoubleArray(8)

        fun add(value: Double) {
            for (i in 0 until 8) {
                if (row[i] == 0.0) continue
                for (j in 0 until 8) system[9 * i + j] += row[i] * row[j]
                system[9 * i + 8] += row[i] * value
            }
        }
        for (i in taken) {
            val p = points[i]
            row.fill(0.0)
            row[0] = p.x
            row[1] = p.y
            row[2] = 1.0
            row[6] = -p.u * p.x
            row[7] = -p.u * p.y
            add(p.u)
            row.fill(0.0)
            row[3] = p.x
            row[4] = p.y
            row[5] = 1.0
            row[6] = -p.v * p.x
            row[7] = -p.v * p.y
            add(p.v)
        }

        for (column in 0 until 8) {
            var pivot = column
            for (other in column + 1 until 8) {
                if (abs(system[9 * other + column]) > abs(system[9 * pivot + column])) pivot = other
            }
            // Points on a line hold no surface.
            if (abs(system[9 * pivot + column]) < 1e-9) return false
            if (pivot != column) {
                for (j in 0 until 9) {
                    val swapped = system[9 * column + j]
                    system[9 * column + j] = system[9 * pivot + j]
                    system[9 * pivot + j] = swapped
                }
            }
            for (other in 0 until 8) {
                if (other == column) continue
                val factor = system[9 * other + column] / system[9 * column + column]
                for (j in column until 9) system[9 * other + j] -= factor * system[9 * column + j]
            }
        }
        for (i in 0 until 8) surface[i] = system[9 * i + 8] / system[9 * i + i]

        return true
    }
}
