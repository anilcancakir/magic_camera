package com.anilcancakir.magic_camera

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean

private const val FRAME_QUALITY = 80

/** No detection model takes a larger picture. */
private const val LONGEST_INPUT = 1280

/**
 * The detectors of one session. CameraX hands it frames on the analysis thread;
 * everything else, its reports included, is on the main thread.
 */
internal class Detectors(
    private val context: Context,
    private val main: Handler,
    private val report: Report,
    private val senses: Senses,
) : ImageAnalysis.Analyzer {
    interface Report {
        /** The first frame of the session is there. */
        fun firstFrame()

        fun result(result: Map<String, Any?>)

        fun frame(frame: Map<String, Any?>)

        /** Why [key] does not run, null when it runs again. */
        fun detector(
            key: String,
            reason: String?,
        )
    }

    /** The part of the picture that the frames show. */
    @Volatile
    var shared: Box = Box.WHOLE

    @Volatile
    private var running: List<Detector> = emptyList()

    @Volatile
    private var hasFrame = false

    private var isPaused = false

    /** Apart from the analysis thread, which every other detector waits for. */
    private val signals: Executor = singleThread("magic_camera signals")

    /** Apart too: a model takes seconds to load. */
    private val models: Executor = singleThread("magic_camera models")

    val isEmpty: Boolean get() = running.isEmpty()

    /** Runs [specs]. A detector that is the same as before, however often, keeps running. */
    fun set(specs: List<DetectorSpec>) {
        val before = running
        val kept = before.filter { old -> specs.any { old.spec.runsLike(it) } }
        kept.forEach { old -> old.paceAs(specs.first { old.spec.runsLike(it) }) }
        val (possible, missing) =
            specs.filter { spec -> kept.none { it.spec == spec } }.partition { it.kind.isAvailable }
        running = kept + possible.map(::Detector)
        (before - kept.toSet()).forEach { it.close() }
        senses.use(running.any { it.spec.kind == DetectorKind.SIGNALS })

        missing.forEach { report.detector(it.key, "missingLibrary") }
        if (isPaused) possible.forEach { report.detector(it.key, "pausedWhileRecording") }
    }

    fun pause() {
        isPaused = true
        running.filterNot { it.isDead }.forEach { report.detector(it.spec.key, "pausedWhileRecording") }
    }

    fun resume() {
        if (!isPaused) return

        isPaused = false
        running.filterNot { it.isDead }.forEach { report.detector(it.spec.key, null) }
    }

    fun close() {
        val before = running
        running = emptyList()
        before.forEach { it.close() }
        senses.use(false)
    }

    override fun analyze(image: ImageProxy) {
        val frame = Shared(image::close)
        try {
            if (!hasFrame) {
                hasFrame = true
                main.post(report::firstFrame)
            }
            running.forEach { it.offer(image, frame) }
        } finally {
            frame.release()
        }
    }

    private inner class Detector(
        @Volatile var spec: DetectorSpec,
    ) {
        private val gate = FrameGate(spec.everyMs)

        private var hasFailed = false

        /** The grey copy of the frame before, on [signals] only. */
        private var previous: List<Grey>? = null

        fun paceAs(next: DetectorSpec) {
            spec = next
            gate.everyMs = next.everyMs
        }

        /** Its model failed, and it runs no more. */
        var isDead = false
            private set

        fun offer(
            image: ImageProxy,
            frame: Shared,
        ) {
            if (!gate.enter(SystemClock.elapsedRealtime())) return

            frame.hold()
            when (spec.kind) {
                DetectorKind.FRAMES -> encode(image, frame)
                DetectorKind.OBJECTS -> find(image, frame)
                DetectorKind.SIGNALS -> sense(image, frame)
                else -> read(image, frame)
            }
        }

        /** The model runs for long, so it gets a copy and the camera its frame back. */
        private fun find(
            image: ImageProxy,
            frame: Shared,
        ) {
            val upright: Bitmap
            val taken = image.takenAt()
            try {
                val turns = image.imageInfo.rotationDegrees / 90
                upright = image.toBitmap().cut(image.crop(), turns, LONGEST_INPUT, isMirrored = false)
            } finally {
                frame.release()
            }
            val follow = spec.follow
            val onRead: (Reading) -> Unit = { reading ->
                // On the model's thread, while the next frames are dropped.
                val linked =
                    if (follow == null || reading !is Reading.Objects) {
                        emptyMap()
                    } else {
                        link(FrameMemories.of(follow), upright, shared)
                    }
                main.post { finish(reading, Box.WHOLE, linked + ("at" to taken)) }
            }
            models.execute {
                try {
                    Readers.objects.use(spec, { readerOf(context, spec) }, onRead) { reader, done ->
                        reader.read(Picture.Photo(upright), done)
                    }
                } catch (error: IOException) {
                    onRead(Reading.Failed(error))
                } catch (error: RuntimeException) {
                    onRead(Reading.Failed(error))
                }
            }
        }

        private fun sense(
            image: ImageProxy,
            frame: Shared,
        ) {
            val grey: Grey
            val taken = image.takenAt()
            try {
                grey = image.grey(spec.maxSide!!)
            } finally {
                frame.release()
            }
            signals.execute {
                val pyramid = pyramidOf(grey)
                val motion = previous?.let { motionBetween(it, pyramid) } ?: Motion.NONE
                previous = pyramid
                val sharpness = sharpnessOf(grey)
                val brightness = brightnessOf(grey)
                main.post {
                    if (gate.leave()) {
                        // The motion is a share of the frame, which the picture may be larger than.
                        report.result(
                            mapOf(
                                "detector" to spec.key,
                                "sharpness" to sharpness,
                                "brightness" to brightness,
                                "sideways" to motion.sideways * shared.width,
                                "up" to motion.up * shared.height,
                                "scale" to motion.scale,
                                "confidence" to motion.confidence,
                                "at" to taken,
                            ) + senses.read(),
                        )
                    }
                }
            }
        }

        @OptIn(ExperimentalGetImage::class)
        private fun read(
            image: ImageProxy,
            frame: Shared,
        ) {
            val picture = Picture.Frame(image.image!!, image.imageInfo.rotationDegrees)
            val crop = image.uprightCrop()
            // The first of an answer and a throw counts.
            val isRead = AtomicBoolean()
            val onRead = { reading: Reading ->
                if (isRead.compareAndSet(false, true)) {
                    frame.release()
                    main.post { finish(reading, crop) }
                }
            }
            try {
                Readers.shared.use(spec, { readerOf(context, spec) }, onRead) { reader, done ->
                    reader.read(picture, done)
                }
            } catch (error: IOException) {
                onRead(Reading.Failed(error))
            } catch (error: RuntimeException) {
                onRead(Reading.Failed(error))
            }
        }

        private fun finish(
            reading: Reading,
            crop: Box,
            beside: Map<String, Any?> = emptyMap(),
        ) {
            if (!gate.leave()) return

            if (reading is Reading.Failed) {
                if (!hasFailed) report.detector(spec.key, "modelFailed")
                hasFailed = true
                // A model that cannot be loaded fails with every frame. The next
                // start tries it again.
                if (spec.kind == DetectorKind.MODEL || spec.kind == DetectorKind.OBJECTS) {
                    isDead = true
                    close()
                }
                return
            }

            if (hasFailed) report.detector(spec.key, null)
            hasFailed = false
            report.result(reading.toMap(spec.key) { it.relativeTo(crop).within(shared) } + beside)
        }

        private fun encode(
            image: ImageProxy,
            frame: Shared,
        ) {
            val upright: Bitmap
            try {
                val turns = image.imageInfo.rotationDegrees / 90
                upright = image.toBitmap().cut(image.crop(), turns, spec.maxSide, isMirrored = false)
            } finally {
                frame.release()
            }
            val bytes = ByteArrayOutputStream()
            upright.compress(Bitmap.CompressFormat.JPEG, spec.quality ?: FRAME_QUALITY, bytes)
            main.post {
                if (gate.leave()) {
                    report.frame(
                        mapOf(
                            "detector" to spec.key,
                            "bytes" to bytes.toByteArray(),
                            "width" to upright.width,
                            "height" to upright.height,
                        ),
                    )
                }
            }
        }

        fun close() = gate.close()
    }
}

/** What the use cases share of this frame, as it lies in the buffer. */
internal fun ImageProxy.crop(): Box =
    Box.ofPixels(cropRect.left, cropRect.top, cropRect.right, cropRect.bottom, width, height)

private fun ImageProxy.uprightCrop(): Box = crop().turned(imageInfo.rotationDegrees / 90)

/** When the camera took it, in ms of its clock. */
private fun ImageProxy.takenAt(): Double = imageInfo.timestamp / 1e6

/** How the frame in [upright], the [shared] part of the picture, links to earlier ones. */
private fun link(
    memory: FrameMemory,
    upright: Bitmap,
    shared: Box,
): Map<String, Any?> {
    val started = SystemClock.elapsedRealtimeNanos()
    val pixels = IntArray(upright.width * upright.height)
    upright.getPixels(pixels, 0, upright.width, 0, 0, upright.width, upright.height)
    val grey =
        greyOf(upright.width, upright.height, FEATURE_SIDE) { x, y ->
            val pixel = pixels[y * upright.width + x]
            (29 * (pixel and 0xFF) + 150 * (pixel shr 8 and 0xFF) + 77 * (pixel shr 16 and 0xFF)) shr 8
        }
    val linked = memory.add(FeatureReader.read(grey), grey.width, grey.height)
    // The points are places of the frame, which the picture may be larger than.
    val links =
        linked.links.map { link ->
            val points =
                FloatArray(link.points.size) { i ->
                    val value = link.points[i]
                    if (i % 2 == 0) {
                        (shared.left + value * shared.width).toFloat()
                    } else {
                        (shared.top + value * shared.height).toFloat()
                    }
                }
            mapOf("frame" to link.frame, "points" to points)
        }

    return mapOf(
        "frame" to linked.frame,
        "key" to linked.isKey,
        "dropped" to linked.dropped,
        "width" to grey.width / shared.width,
        "height" to grey.height / shared.height,
        "linked" to (SystemClock.elapsedRealtimeNanos() - started) / 1e6,
        "links" to links,
    )
}

/** The part of the frame that is shared, upright and grey, from its brightness plane. */
private fun ImageProxy.grey(side: Int): Grey {
    val plane = planes[0]
    val bytes = plane.buffer
    val rowStride = plane.rowStride
    val pixelStride = plane.pixelStride
    val crop = cropRect
    val turns = (imageInfo.rotationDegrees / 90).mod(4)
    val isOnItsSide = turns % 2 == 1

    return greyOf(
        if (isOnItsSide) crop.height() else crop.width(),
        if (isOnItsSide) crop.width() else crop.height(),
        side,
    ) { x, y ->
        val column: Int
        val row: Int
        when (turns) {
            0 -> {
                column = x
                row = y
            }
            1 -> {
                column = y
                row = crop.height() - 1 - x
            }
            2 -> {
                column = crop.width() - 1 - x
                row = crop.height() - 1 - y
            }
            else -> {
                column = crop.width() - 1 - y
                row = x
            }
        }
        bytes.get((crop.top + row) * rowStride + (crop.left + column) * pixelStride).toInt() and 0xFF
    }
}
