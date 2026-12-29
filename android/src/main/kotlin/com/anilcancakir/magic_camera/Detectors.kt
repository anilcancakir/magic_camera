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
    /** The frames are larger than any detector needs, so they are made small without a full bitmap. */
    private val isFullSize: Boolean,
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

    /** The last one that took the raw frame, on the analysis thread only. */
    private var lastFollower: Detector? = null

    /** Apart from the analysis thread, which every other detector waits for. */
    private val signals: Executor = singleThread("magic_camera signals")

    /** Apart from the signals: a picture takes several milliseconds. */
    private val flows: Executor = singleThread("magic_camera flow")

    /** The last turning that each detector told, by its key, on the sensor's clock. */
    private val toldTurnings = HashMap<String, Long>()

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
        useSenses()

        missing.forEach { report.detector(it.key, "missingLibrary") }
        if (isPaused) possible.forEach { report.detector(it.key, "pausedWhileRecording") }
    }

    fun pause() {
        isPaused = true
        useSenses()
        running.filterNot { it.isDead }.forEach { report.detector(it.spec.key, "pausedWhileRecording") }
    }

    fun resume() {
        if (!isPaused) return

        isPaused = false
        useSenses()
        running.filterNot { it.isDead }.forEach { report.detector(it.spec.key, null) }
    }

    fun close() {
        val before = running
        running = emptyList()
        before.forEach { it.close() }
        useSenses()
        // Its frame is several megabytes, which nothing needs until a camera opens again.
        Pictures.raw.rest()
        main.postDelayed(Pictures.raw::forget, HOLD_LIMIT_MS)
    }

    /** For what reads frames now. */
    private fun useSenses() {
        val reading = if (isPaused) emptyList() else running
        val following = reading.filter { it.spec.kind == DetectorKind.FLOW }.map { it.spec.key }
        senses.use(gravity = reading.any { it.spec.kind == DetectorKind.SIGNALS }, turning = following.isNotEmpty())
        toldTurnings.keys.retainAll(following.toSet())
    }

    override fun analyze(image: ImageProxy) {
        val frame = Shared(image::close)
        try {
            if (!hasFrame) {
                hasFrame = true
                main.post(report::firstFrame)
            }
            // Two that follow share the one raw frame, so the other one is asked first.
            running.sortedBy { it === lastFollower }.forEach { it.offer(image, frame) }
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

        /** Takes a frame on the analysis thread and follows it on [flows], never both at once. */
        private val analyser by lazy(::FlowAnalyser)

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
            // Before the pace, which a frame that finds the raw one held must not count for.
            val isFollowing = spec.follow != null
            if (isFollowing && !Pictures.raw.take()) return
            // Frames arrive unevenly, so half of those 33 ms apart would come too soon for 33 ms.
            val now = if (spec.kind == DetectorKind.FLOW) image.takenAt().toLong() else SystemClock.elapsedRealtime()
            if (!gate.enter(now)) {
                if (isFollowing) Pictures.raw.release()
                return
            }

            if (isFollowing) lastFollower = this
            frame.hold()
            when (spec.kind) {
                DetectorKind.FRAMES -> encode(image, frame)
                DetectorKind.OBJECTS -> find(image, frame)
                DetectorKind.SIGNALS -> sense(image, frame)
                DetectorKind.FLOW -> follow(image, frame)
                else -> read(image, frame)
            }
        }

        /** The model runs for long, so it gets a copy and the camera its frame back. */
        private fun find(
            image: ImageProxy,
            frame: Shared,
        ) {
            val follow = spec.follow
            val turns = image.imageInfo.rotationDegrees / 90
            val taken = image.takenAt()
            var raw: Nv21? = null
            var small: Bitmap? = null
            var isCopied = false
            try {
                if (follow != null) raw = image.toNv21(Pictures.raw::bytes)
                if (raw == null || !isFullSize) {
                    small = image.toBitmap().cut(image.crop(), turns, LONGEST_INPUT, isMirrored = false)
                }
                isCopied = true
            } finally {
                frame.release()
                if (!isCopied && follow != null) Pictures.raw.release()
            }
            models.execute {
                val upright = small ?: raw!!.upright(turns, LONGEST_INPUT).toBitmap()
                val onRead: (Reading) -> Unit = { reading ->
                    if (follow == null || raw == null) {
                        main.post { finish(reading, mapOf("at" to taken)) { it.within(shared) } }
                    } else {
                        follow(reading, follow, upright, raw, turns, taken)
                    }
                }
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

        /**
         * Links the frame and holds it for Dart, on the model's thread, while the next frames are
         * dropped.
         */
        private fun follow(
            reading: Reading,
            follow: Long,
            upright: Bitmap,
            raw: Nv21,
            turns: Int,
            taken: Double,
        ) {
            if (reading !is Reading.Objects) {
                Pictures.raw.release()
                main.post { finish(reading) { it } }
                return
            }

            // Once, so that the boxes, the points and the kept picture are of the same place.
            val area = shared
            val seen = reading.inPicture { it.within(area) }
            val (number, linked) = link(FrameMemories.of(follow), upright, area)
            val sharpness =
                FloatArray(seen.found.size) {
                    raw.boxSharpness(seen.found[it].box.relativeTo(area), turns).toFloat()
                }
            val isOnItsSide = turns % 2 == 1
            val full =
                mapOf(
                    "fullWidth" to (if (isOnItsSide) raw.height else raw.width) / area.width,
                    "fullHeight" to (if (isOnItsSide) raw.width else raw.height) / area.height,
                    "area" to area.toMap(),
                    "boxSharpness" to sharpness,
                    "at" to taken,
                )
            Pictures.raw.hold(number, Raw(raw, turns, area))
            main.post {
                // Dart never hears of a frame of a detector that is gone, so it does not let go of it.
                if (!finish(seen, linked + full) { it }) Pictures.raw.release(number)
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

        private fun follow(
            image: ImageProxy,
            frame: Shared,
        ) {
            val taken = image.takenAt()
            val area = shared
            try {
                val luma = image.planes[0]
                val crop = image.cropRect
                analyser.take(
                    Plane(luma.buffer, luma.rowStride, luma.pixelStride),
                    PixelBox(crop.left, crop.top, crop.width(), crop.height()),
                    image.imageInfo.rotationDegrees / 90,
                )
            } finally {
                frame.release()
            }
            flows.execute {
                val found = analyser.follow().within(area)
                main.post { if (gate.leave()) report.result(resultOf(found, taken)) }
            }
        }

        private fun resultOf(
            found: FlowFound,
            taken: Double,
        ): Map<String, Any?> {
            val turns = senses.turns(toldTurnings[spec.key], (taken * 1e6).toLong())
            turns.last?.let { toldTurnings[spec.key] = it }

            return mapOf(
                "detector" to spec.key,
                "at" to taken,
                "numbers" to found.numbers,
                "points" to found.points,
                "turns" to turns.rows,
                "focal" to senses.focal(),
            )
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
                    main.post { finish(reading) { it.relativeTo(crop).within(shared) } }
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

        /**
         * Reports [reading] with its places moved into the picture by [placed]. False when nobody
         * wants it any more.
         */
        private fun finish(
            reading: Reading,
            beside: Map<String, Any?> = emptyMap(),
            placed: (Box) -> Box,
        ): Boolean {
            if (!gate.leave()) return false

            if (reading is Reading.Failed) {
                if (!hasFailed) report.detector(spec.key, "modelFailed")
                hasFailed = true
                // A model that cannot be loaded fails with every frame. The next
                // start tries it again.
                if (spec.kind == DetectorKind.MODEL || spec.kind == DetectorKind.OBJECTS) {
                    isDead = true
                    close()
                }
                return true
            }

            if (hasFailed) report.detector(spec.key, null)
            hasFailed = false
            report.result(reading.toMap(spec.key, placed) + beside)

            return true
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

/** A copy of what the use cases share of this frame, in the bytes that [into] gives for a size. */
private fun ImageProxy.toNv21(into: (Int) -> ByteArray): Nv21 {
    val (luma, u, v) = planes.map { Plane(it.buffer, it.rowStride, it.pixelStride) }
    val crop = PixelBox(cropRect.left, cropRect.top, cropRect.width(), cropRect.height())

    return Nv21.copyOf(crop, luma, u, v, into)
}

/**
 * The number of the frame in [upright], the [shared] part of the picture, and how it links to
 * earlier ones.
 */
private fun link(
    memory: FrameMemory,
    upright: Bitmap,
    shared: Box,
): Pair<Long, Map<String, Any?>> {
    val started = SystemClock.elapsedRealtimeNanos()
    val pixels = upright.toPixels().colours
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

    return linked.frame to
        mapOf(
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
