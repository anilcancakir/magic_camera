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
        var left = found.indices.toList()
        val isKept = BooleanArray(found.size)
        val random = SeededRandom(1)
        // One scale for both axes, so that a distance stays one.
        val unit = max(width, height) / 2
        val points =
            found.map { match ->
                Point(
                    (a.x[match.from] * width - width / 2) / unit,
                    (a.y[match.from] * height - height / 2) / unit,
                    (b.x[match.to] * width - width / 2) / unit,
                    (b.y[match.to] * height - height / 2) / unit,
                )
            }

        for (surface in 0 until SURFACES) {
            if (left.size < LEAST_LEFT) break
            val agreeing = Homography.agreeing(points, left, REACH / unit, MOST_TRIES, random) ?: break
            if (agreeing.size < LEAST_AGREEING || agreeing.size < LEAST_SHARE * left.size) break

            agreeing.forEach { isKept[it] = true }
            left = left.filter { !isKept[it] }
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
    /** The points that agree with the best surface found by RANSAC, null without one. */
    fun agreeing(
        points: List<Point>,
        among: List<Int>,
        reach: Double,
        tries: Int,
        random: SeededRandom,
    ): List<Int>? {
        if (among.size < 4) return null

        var best: List<Int> = emptyList()
        var needed = tries
        var attempt = 0
        while (attempt < needed) {
            attempt++
            val sample = ArrayList<Int>(4)
            while (sample.size < 4) {
                val one = among[random.next(among.size)]
                if (one !in sample) sample.add(one)
            }
            val surface = solve(points, sample) ?: continue

            val fitting = within(surface, points, among, reach)
            if (fitting.size <= best.size) continue

            best = fitting
            // Enough tries to have drawn four good points with 99.5 %.
            val share = best.size.toDouble() / among.size
            if (share >= 1) break
            val all = ln(1 - share * share * share * share)
            if (all < 0) needed = min(tries, ceil(ln(0.005) / all).toInt())
        }

        // Once more from everything that agreed.
        if (best.size < 4) return null
        val surface = solve(points, best) ?: return null
        val refitted = within(surface, points, among, reach)

        return if (refitted.size >= best.size) refitted else best
    }

    private fun within(
        h: DoubleArray,
        points: List<Point>,
        among: List<Int>,
        reach: Double,
    ): List<Int> =
        among.filter { i ->
            val p = points[i]
            val w = h[6] * p.x + h[7] * p.y + 1
            if (w <= 1e-6) {
                false
            } else {
                val du = (h[0] * p.x + h[1] * p.y + h[2]) / w - p.u
                val dv = (h[3] * p.x + h[4] * p.y + h[5]) / w - p.v
                du * du + dv * dv <= reach * reach
            }
        }

    /** Least squares over the normal equations of the taken points, exact for four. */
    private fun solve(
        points: List<Point>,
        taken: List<Int>,
    ): DoubleArray? {
        val system = Array(8) { DoubleArray(9) }

        fun add(
            row: DoubleArray,
            value: Double,
        ) {
            for (i in 0 until 8) {
                if (row[i] == 0.0) continue
                for (j in 0 until 8) system[i][j] += row[i] * row[j]
                system[i][8] += row[i] * value
            }
        }
        for (i in taken) {
            val p = points[i]
            add(doubleArrayOf(p.x, p.y, 1.0, 0.0, 0.0, 0.0, -p.u * p.x, -p.u * p.y), p.u)
            add(doubleArrayOf(0.0, 0.0, 0.0, p.x, p.y, 1.0, -p.v * p.x, -p.v * p.y), p.v)
        }

        for (column in 0 until 8) {
            var pivot = column
            for (row in column + 1 until 8) {
                if (abs(system[row][column]) > abs(system[pivot][column])) pivot = row
            }
            // Points on a line hold no surface.
            if (abs(system[pivot][column]) < 1e-9) return null
            val swapped = system[column]
            system[column] = system[pivot]
            system[pivot] = swapped
            for (row in 0 until 8) {
                if (row == column) continue
                val factor = system[row][column] / system[column][column]
                for (j in column until 9) system[row][j] -= factor * system[column][j]
            }
        }

        return DoubleArray(8) { system[it][8] / system[it][it] }
    }
}
