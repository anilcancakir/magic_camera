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
import java.util.concurrent.atomic.AtomicBoolean

private const val FRAME_QUALITY = 80

/**
 * The detectors of one session. CameraX hands it frames on the analysis thread;
 * everything else, its reports included, is on the main thread.
 */
internal class Detectors(
    private val context: Context,
    private val main: Handler,
    private val report: Report,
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

    /**
     * The one that reads its first frame. ML Kit once crashed the process while
     * two clients started at the same time, so the others wait for it.
     */
    @Volatile
    private var starting: Detector? = null

    @Volatile
    private var hasFrame = false

    private var isPaused = false

    val isEmpty: Boolean get() = running.isEmpty()

    /** Runs [specs]. A detector that is the same as before keeps running. */
    fun set(specs: List<DetectorSpec>) {
        val before = running
        val kept = before.filter { it.spec in specs }
        val (possible, missing) =
            specs.filter { spec -> kept.none { it.spec == spec } }.partition { it.kind.isAvailable }
        running = kept + possible.map(::Detector)
        (before - kept.toSet()).forEach { it.close() }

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
        val spec: DetectorSpec,
    ) {
        private val gate = FrameGate(spec.everyMs)

        /** Made on the analysis thread, for the first frame, and read behind the [gate]. */
        private var reader: Reader? = null

        @Volatile
        private var hasStarted = spec.kind == DetectorKind.FRAMES

        private var hasFailed = false

        /** Its model failed, and it runs no more. */
        var isDead = false
            private set

        fun offer(
            image: ImageProxy,
            frame: Shared,
        ) {
            if (!hasStarted && starting != null) return
            if (!gate.enter(SystemClock.elapsedRealtime())) return

            if (!hasStarted) starting = this
            frame.hold()
            if (spec.kind == DetectorKind.FRAMES) encode(image, frame) else read(image, frame)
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
                val reader = reader ?: readerOf(context, spec).also { reader = it }
                reader.read(picture, onRead)
            } catch (error: IOException) {
                onRead(Reading.Failed(error))
            } catch (error: RuntimeException) {
                onRead(Reading.Failed(error))
            }
        }

        private fun finish(
            reading: Reading,
            crop: Box,
        ) {
            hasStarted = true
            if (starting === this) starting = null
            if (!gate.leave()) {
                reader?.close()
                return
            }

            if (reading is Reading.Failed) {
                if (!hasFailed) report.detector(spec.key, "modelFailed")
                hasFailed = true
                // A model that cannot be loaded fails with every frame. The next
                // start tries it again.
                if (spec.kind == DetectorKind.MODEL) {
                    isDead = true
                    close()
                }
                return
            }

            if (hasFailed) report.detector(spec.key, null)
            hasFailed = false
            report.result(reading.toMap(spec.key) { it.relativeTo(crop).within(shared) })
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

        fun close() {
            if (gate.close()) reader?.close()
        }
    }
}

/** What the use cases share of this frame, as it lies in the buffer. */
internal fun ImageProxy.crop(): Box =
    Box.ofPixels(cropRect.left, cropRect.top, cropRect.right, cropRect.bottom, width, height)

private fun ImageProxy.uprightCrop(): Box = crop().turned(imageInfo.rotationDegrees / 90)
