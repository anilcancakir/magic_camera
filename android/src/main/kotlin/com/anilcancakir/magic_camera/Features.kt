package com.anilcancakir.magic_camera

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

// Corners and what they look like, without Android. Features.swift has the same constants, the
// same sampling pattern and the same arithmetic, and both are tested on the pictures of
// test/fixtures/links with the same numbers.

/** The corners of one picture, the strongest first. Places are parts of the picture. */
internal class Features(
    val x: FloatArray,
    val y: FloatArray,
    /** Four words, 256 bits, a corner. */
    val words: LongArray,
) {
    val count: Int get() = x.size
}

/** The same numbers on both platforms from the same seed. */
internal class SeededRandom(
    private var state: Long,
) {
    /** From 0 to below [bound]. */
    fun next(bound: Int): Int {
        state = state * 6364136223846793005L + 1442695040888963407L
        return ((state ushr 33) % bound).toInt()
    }
}

/** The long side of the grey copy that features are read from. */
internal const val FEATURE_SIDE = 640

internal object FeatureReader {
    private const val MOST = 600
    private const val FAST_THRESHOLD = 8
    private const val LEVELS = 8
    private const val LEVEL_SCALE = 1.2

    /** No corner nearer the edge: the turned pattern and its blur reach that far. */
    private const val BORDER = 19

    private const val ORIENTATION_REACH = 15
    private const val TURNS = 30
    private const val BLUR_REACH = 2
    private const val PATTERN_SEED = 0x6d61676963L

    /** 256 pairs of places around a corner, as x1, y1, x2, y2, denser near the middle. */
    val pattern: IntArray =
        run {
            val random = SeededRandom(PATTERN_SEED)

            fun place() = random.next(9) + random.next(9) + random.next(9) - 12
            val numbers = ArrayList<Int>(1024)
            while (numbers.size < 1024) {
                val pair = intArrayOf(place(), place(), place(), place())
                if (pair[0] != pair[2] || pair[1] != pair[3]) pair.forEach { numbers.add(it) }
            }
            numbers.toIntArray()
        }

    /** The pattern turned in steps of 12 degrees. */
    private val turned: Array<IntArray> =
        Array(TURNS) { turn ->
            val angle = turn * 2 * Math.PI / TURNS
            val cosine = cos(angle)
            val sine = sin(angle)
            val numbers = IntArray(pattern.size)
            for (i in pattern.indices step 2) {
                val x = pattern[i].toDouble()
                val y = pattern[i + 1].toDouble()
                numbers[i] = floor(x * cosine - y * sine + 0.5).toInt()
                numbers[i + 1] = floor(x * sine + y * cosine + 0.5).toInt()
            }
            numbers
        }

    /** The half width of the orientation circle in each of its rows. */
    private val circle =
        IntArray(ORIENTATION_REACH + 1) {
            sqrt((ORIENTATION_REACH * ORIENTATION_REACH - it * it).toDouble()).toInt()
        }

    private val ringX = intArrayOf(0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1)
    private val ringY = intArrayOf(-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3)

    private class Spotted(
        val x: Int,
        val y: Int,
        val score: Int,
        var response: Double = 0.0,
    )

    private class Corner(
        val response: Double,
        val level: Int,
        val x: Int,
        val y: Int,
        val words: LongArray,
    )

    fun read(grey: Grey): Features {
        val corners = ArrayList<Corner>()
        var pixels = grey.pixels
        var width = grey.width
        var height = grey.height

        // Each level gets its share of the corners by its width.
        val shrink = 1 / LEVEL_SCALE
        var share = MOST * (1 - shrink) / (1 - shrink.pow(LEVELS))
        for (level in 0 until LEVELS) {
            if (level > 0) {
                val scale = LEVEL_SCALE.pow(level)
                val nextWidth = (grey.width / scale + 0.5).toInt()
                val nextHeight = (grey.height / scale + 0.5).toInt()
                pixels = resized(pixels, width, height, nextWidth, nextHeight)
                width = nextWidth
                height = nextHeight
            }
            if (width <= 2 * BORDER || height <= 2 * BORDER) break

            corners += read(pixels, width, height, level, (share + 0.5).toInt())
            share *= shrink
        }

        corners.sortWith(
            compareByDescending<Corner> { it.response }.thenBy { it.level }.thenBy { it.y }.thenBy { it.x },
        )

        val count = min(corners.size, MOST)
        val x = FloatArray(count)
        val y = FloatArray(count)
        val words = LongArray(4 * count)
        for (i in 0 until count) {
            val corner = corners[i]
            val scale = LEVEL_SCALE.pow(corner.level)
            val levelWidth = floor(grey.width / scale + 0.5)
            val levelHeight = floor(grey.height / scale + 0.5)
            x[i] = ((corner.x + 0.5) / levelWidth).toFloat()
            y[i] = ((corner.y + 0.5) / levelHeight).toFloat()
            corner.words.copyInto(words, 4 * i)
        }

        return Features(x, y, words)
    }

    /** Bilinear, in steps of 1/2048, so that no platform rounds otherwise. */
    private fun resized(
        pixels: IntArray,
        width: Int,
        height: Int,
        outWidth: Int,
        outHeight: Int,
    ): IntArray {
        val out = IntArray(outWidth * outHeight)
        val lefts = IntArray(outWidth)
        val rights = IntArray(outWidth)
        val shares = IntArray(outWidth)
        for (x in 0 until outWidth) {
            val at = max(0, (2 * x + 1) * width * 1024 / outWidth - 1024)
            lefts[x] = min(at shr 11, width - 1)
            rights[x] = min(lefts[x] + 1, width - 1)
            shares[x] = at and 2047
        }
        for (y in 0 until outHeight) {
            val at = max(0, (2 * y + 1) * height * 1024 / outHeight - 1024)
            val first = min(at shr 11, height - 1)
            val top = first * width
            val bottom = min(first + 1, height - 1) * width
            val down = at and 2047
            for (x in 0 until outWidth) {
                val across = shares[x]
                val upper = pixels[top + lefts[x]] * (2048 - across) + pixels[top + rights[x]] * across
                val lower = pixels[bottom + lefts[x]] * (2048 - across) + pixels[bottom + rights[x]] * across
                val value = (upper shr 4) * (2048 - down) + (lower shr 4) * down + (1 shl 17)
                out[y * outWidth + x] = value shr 18
            }
        }

        return out
    }

    private fun read(
        image: IntArray,
        width: Int,
        height: Int,
        level: Int,
        quota: Int,
    ): List<Corner> {
        val score = fast(image, width, height)

        // 1. Only a corner stronger than those around it counts.
        val strong = ArrayList<Spotted>()
        for (y in BORDER until height - BORDER) {
            for (x in BORDER until width - BORDER) {
                val at = y * width + x
                val own = score[at]
                if (own == 0) continue
                if (own <= score[at - width - 1] || own <= score[at - width] ||
                    own <= score[at - width + 1] || own <= score[at - 1] ||
                    own < score[at + 1] || own < score[at + width - 1] ||
                    own < score[at + width] || own < score[at + width + 1]
                ) {
                    continue
                }
                strong.add(Spotted(x, y, own))
            }
        }

        // 2. The level's share, the ones most like a corner and not an edge. The costly measure is
        // taken of twice the share only, the clearest ones.
        strong.sortWith(compareByDescending<Spotted> { it.score }.thenBy { it.y }.thenBy { it.x })
        val found = ArrayList(strong.subList(0, min(strong.size, 2 * quota)))
        found.forEach { it.response = harris(image, width, it.x, it.y) }
        found.sortWith(compareByDescending<Spotted> { it.response }.thenBy { it.y }.thenBy { it.x })

        // 3. What each looks like, turned as the light around it lies.
        val smooth = blurred(image, width, height)

        return found.subList(0, min(found.size, quota)).map { corner ->
            val places = turned[turn(image, width, corner.x, corner.y)]
            val words = LongArray(4)
            for (bit in 0 until 256) {
                val first = (corner.y + places[4 * bit + 1]) * width + corner.x + places[4 * bit]
                val second = (corner.y + places[4 * bit + 3]) * width + corner.x + places[4 * bit + 2]
                if (smooth[first] < smooth[second]) words[bit shr 6] = words[bit shr 6] or (1L shl (bit and 63))
            }
            Corner(corner.response, level, corner.x, corner.y, words)
        }
    }

    /** FAST 9 of 16: the sum of what the ring differs beyond the threshold, 0 for no corner. */
    private fun fast(
        image: IntArray,
        width: Int,
        height: Int,
    ): IntArray {
        val ring = IntArray(16) { ringY[it] * width + ringX[it] }
        val scores = IntArray(width * height)
        for (y in BORDER - 1 until height - BORDER + 1) {
            for (x in BORDER - 1 until width - BORDER + 1) {
                val at = y * width + x
                val high = image[at] + FAST_THRESHOLD
                val low = image[at] - FAST_THRESHOLD

                // Nine in a row hold one of any two opposite ring points, which most pixels fail at
                // once, and at least two of the four at the compass points.
                val north = image[at + ring[0]]
                val south = image[at + ring[8]]
                if (north <= high && south <= high && north >= low && south >= low) continue

                var brighter = 0
                var darker = 0
                for (i in 0 until 16 step 4) {
                    val value = image[at + ring[i]]
                    if (value > high) brighter++
                    if (value < low) darker++
                }
                if (brighter < 2 && darker < 2) continue

                var light = 0
                var dark = 0
                var sum = 0
                for (i in 0 until 16) {
                    val value = image[at + ring[i]]
                    if (value > high) {
                        light = light or (1 shl i)
                        sum += value - high
                    } else if (value < low) {
                        dark = dark or (1 shl i)
                        sum += low - value
                    }
                }
                if (hasNine(light) || hasNine(dark)) scores[at] = sum
            }
        }

        return scores
    }

    private fun hasNine(mask: Int): Boolean {
        var run = mask or (mask shl 16)
        repeat(8) { run = run and (run ushr 1) }

        return run != 0
    }

    /** Harris' measure over 7 by 7 pixels. */
    private fun harris(
        image: IntArray,
        width: Int,
        x: Int,
        y: Int,
    ): Double {
        var across = 0L
        var down = 0L
        var both = 0L
        for (row in y - 3..y + 3) {
            for (column in x - 3..x + 3) {
                val at = row * width + column
                val dx =
                    image[at - width + 1] - image[at - width - 1] +
                        2 * (image[at + 1] - image[at - 1]) +
                        image[at + width + 1] - image[at + width - 1]
                val dy =
                    image[at + width - 1] - image[at - width - 1] +
                        2 * (image[at + width] - image[at - width]) +
                        image[at + width + 1] - image[at - width + 1]
                across += dx.toLong() * dx
                down += dy.toLong() * dy
                both += dx.toLong() * dy
            }
        }
        val trace = across.toDouble() + down.toDouble()

        return across.toDouble() * down.toDouble() - both.toDouble() * both.toDouble() - 0.04 * trace * trace
    }

    /** The turn step towards the brighter half of the circle around the corner. */
    private fun turn(
        image: IntArray,
        width: Int,
        x: Int,
        y: Int,
    ): Int {
        var right = 0L
        var below = 0L
        for (row in -ORIENTATION_REACH..ORIENTATION_REACH) {
            val half = circle[abs(row)]
            val at = (y + row) * width + x
            for (column in -half..half) {
                val value = image[at + column]
                right += column * value
                below += row * value
            }
        }
        val angle = atan2(below.toDouble(), right.toDouble())
        val step = floor(angle / (2 * Math.PI / TURNS) + 0.5).toInt()

        return (step + TURNS) % TURNS
    }

    /** The sum of the 5 by 5 pixels around each one. */
    private fun blurred(
        image: IntArray,
        width: Int,
        height: Int,
    ): IntArray {
        val rows = IntArray(width * height)
        val sums = IntArray(width * height)
        for (y in 0 until height) {
            for (x in BLUR_REACH until width - BLUR_REACH) {
                val at = y * width + x
                rows[at] = image[at - 2] + image[at - 1] + image[at] + image[at + 1] + image[at + 2]
            }
        }
        for (y in BLUR_REACH until height - BLUR_REACH) {
            for (x in 0 until width) {
                val at = y * width + x
                sums[at] = rows[at - 2 * width] + rows[at - width] + rows[at] + rows[at + width] + rows[at + 2 * width]
            }
        }

        return sums
    }
}
