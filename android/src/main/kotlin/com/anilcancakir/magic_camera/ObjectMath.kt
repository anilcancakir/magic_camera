package com.anilcancakir.magic_camera

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// What the object reader does with numbers, without Android and LiteRT, so that JVM tests reach it.

/** Rows under this are noise that would only fill the channel. */
private const val LEAST_SCORE = 0.05f

/** A box that covers a better one by more than this is the same thing again. */
private const val MOST_OVERLAP = 0.7

private const val MOST_CLASS = 1e9f

/** The grey around a picture that does not fill the model's input. */
internal const val LETTERBOX_GREY = 114

/** One thing the model found, its [box] in the picture it was asked about. */
internal data class Found(
    val box: Box,
    val score: Float,
    val index: Int,
)

/** How a picture of [width] by [height] lies in a model's input: scaled whole, centred. */
internal data class Letterbox(
    val width: Int,
    val height: Int,
    val inputWidth: Int,
    val inputHeight: Int,
) {
    private val scale = min(inputWidth.toDouble() / width, inputHeight.toDouble() / height)

    /** Of the picture, in pixels of the input. */
    val contentWidth: Int = max(1, (width * scale).roundToInt())
    val contentHeight: Int = max(1, (height * scale).roundToInt())
    val left: Int = (inputWidth - contentWidth) / 2
    val top: Int = (inputHeight - contentHeight) / 2

    /** A box in pixels of the input as a part of the picture. */
    fun boxOf(
        x1: Float,
        y1: Float,
        x2: Float,
        y2: Float,
    ): Box =
        Box(
            (x1 - left).toDouble() / contentWidth,
            (y1 - top).toDouble() / contentHeight,
            (x2 - left).toDouble() / contentWidth,
            (y2 - top).toDouble() / contentHeight,
        ).clamped()
}

/** Where the colours and the sides of an input tensor are. */
internal data class InputShape(
    val width: Int,
    val height: Int,
    /** `1,3,H,W`: a plane for each colour. `1,H,W,3` otherwise. */
    val isPlanar: Boolean,
) {
    companion object {
        fun of(shape: IntArray): InputShape {
            require(shape.size == 4 && shape[0] == 1) { "The model takes no picture: ${shape.contentToString()}" }

            return when {
                shape[3] == 3 -> InputShape(width = shape[2], height = shape[1], isPlanar = false)
                shape[1] == 3 -> InputShape(width = shape[3], height = shape[2], isPlanar = true)
                else -> throw IllegalArgumentException("The model takes no RGB picture: ${shape.contentToString()}")
            }
        }
    }
}

/** Whether an output of [shape] holds detections: `1, N, 6 or more`. */
internal fun isDetections(shape: IntArray): Boolean = shape.size == 3 && shape[0] == 1 && shape[2] >= 6

/**
 * The things in [rows], each `x1, y1, x2, y2, score, class` and [columns] numbers long, the surest
 * first, none under the floor and none that covers a better one.
 */
internal fun decodeDetections(
    rows: FloatArray,
    columns: Int,
    letterbox: Letterbox,
): List<Found> {
    val found =
        (0 until rows.size / columns).mapNotNull { row ->
            val at = row * columns
            val score = rows[at + 4]
            // Also drops a row of NaN.
            if (!(score >= LEAST_SCORE)) return@mapNotNull null

            val box = letterbox.boxOf(rows[at], rows[at + 1], rows[at + 2], rows[at + 3])
            if (!(box.width > 0 && box.height > 0)) return@mapNotNull null

            val index = rows[at + 5]
            // A class that is no number, or past what an index holds, spoils its own row only.
            if (!(abs(index) < MOST_CLASS)) return@mapNotNull null

            Found(box, min(score, 1f), index.roundToInt())
        }

    return withoutOverlaps(found)
}

internal fun withoutOverlaps(found: List<Found>): List<Found> {
    val kept = mutableListOf<Found>()
    for (next in found.sortedByDescending { it.score }) {
        if (kept.none { overlap(it.box, next.box) > MOST_OVERLAP }) kept += next
    }

    return kept
}

/** The area two boxes share, as a part of the area they cover together. */
internal fun overlap(
    one: Box,
    other: Box,
): Double {
    val width = min(one.right, other.right) - max(one.left, other.left)
    val height = min(one.bottom, other.bottom) - max(one.top, other.top)
    if (width <= 0 || height <= 0) return 0.0

    val shared = width * height

    return shared / (one.width * one.height + other.width * other.height - shared)
}

/**
 * A model on the first of [units] that runs it. [open] loads it there and tries it once, and
 * throws where it cannot: some graphics chips load a model and fail on its first run. A model that
 * starts to fail later moves to the next unit once; where there is none, it stays and is run again
 * when asked again. Used on one thread.
 */
internal class Fallback<U, M>(
    private val units: List<U>,
    private val open: (U) -> M,
    private val close: (M) -> Unit,
) {
    private var current: M? = null
    private var index = 0
    private var hasMoved = false

    init {
        openFrom(0)
    }

    val unit: U get() = units[index]

    fun <R> run(use: (M) -> R): R =
        try {
            use(current!!)
        } catch (error: RuntimeException) {
            if (hasMoved || index == units.lastIndex) throw error
            hasMoved = true
            val before = current!!
            openFrom(index + 1)
            close(before)
            use(current!!)
        }

    private fun openFrom(first: Int) {
        var failure: RuntimeException? = null
        for (next in first..units.lastIndex) {
            try {
                current = open(units[next])
                index = next
                return
            } catch (error: RuntimeException) {
                failure = error
            }
        }
        throw failure!!
    }
}

/** A `PowerManager.THERMAL_STATUS_*` as Dart names it. */
internal fun heatOf(status: Int): String =
    when {
        status <= 0 -> "normal"
        status <= 2 -> "light"
        status == 3 -> "serious"
        else -> "critical"
    }
