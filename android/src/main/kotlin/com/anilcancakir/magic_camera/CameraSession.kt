package com.anilcancakir.magic_camera

import android.content.Context
import android.graphics.Bitmap
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.TotalCaptureResult
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.util.Rational
import android.util.Size
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.AspectRatio
import androidx.camera.core.Camera
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraState
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.SessionConfig
import androidx.camera.core.SurfaceOrientedMeteringPointFactory
import androidx.camera.core.UseCase
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.ViewPort
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.VideoCapture
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.Observer
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.io.IOException
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.atan
import kotlin.math.roundToInt

/** A camera that gives no frame by then gives none. */
private const val OPEN_LIMIT_MS = 10_000L

/** How long the camera may be gone before it is lost: CameraX closes and opens it by itself too. */
private const val GONE_LIMIT_MS = 3_000L

/** How long a close waits for Android to say that the camera is free. */
private const val RELEASE_LIMIT_MS = 2_000L

/** A photo is encoded a second time when it is cut and turned. */
private const val SOURCE_QUALITY = 97

internal enum class Resolution(
    val video: Size,
    val photo: ResolutionStrategy,
    val qualities: List<Quality>,
) {
    MEDIUM(Size(960, 720), closestTo(Size(1920, 1440)), listOf(Quality.HD, Quality.SD)),
    HIGH(Size(1440, 1080), closestTo(Size(4000, 3000)), listOf(Quality.FHD, Quality.HD, Quality.SD)),
    MAX(
        Size(1440, 1080),
        ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY,
        listOf(Quality.FHD, Quality.HD, Quality.SD),
    ),
}

/** How large the analysed frames are to be, the smallest first. */
internal enum class Analysis(
    private val size: Size?,
) {
    /** What the [Resolution] says. */
    STANDARD(null),
    FULLHD(Size(1440, 1080)),
    ULTRAHD(Size(2880, 2160)),
    ;

    /** This size and every smaller one, for a camera that does not give the larger ones beside the preview. */
    fun sizes(standard: Size): List<Size> =
        entries
            .filter { it <= this }
            .reversed()
            .map { it.size ?: standard }
            .distinct()
}

private fun closestTo(size: Size): ResolutionStrategy =
    ResolutionStrategy(size, ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)

/** What an `open` asks for. */
internal class OpenRequest(
    val id: Long,
    val cameraId: String?,
    val lens: String,
    val resolution: Resolution,
    val detectors: List<DetectorSpec>,
    val hasVideo: Boolean,
    val analysis: Analysis,
    val keepsScreenOn: Boolean,
)

/**
 * One open camera, on the main thread but for the frames and the files.
 *
 * It binds its use cases to a lifecycle of its own and unbinds only those:
 * CameraX has one provider in a process, which another plugin may use too.
 *
 * Every use case sees one field of view, 4:3 as the sensor is.
 */
internal class CameraSession(
    private val context: Context,
    textures: TextureRegistry,
    private val request: OpenRequest,
    private val files: CameraFiles,
    private val analysis: Executor,
    private val work: Executor,
    /** One of `Surface.ROTATION_0` to `ROTATION_270`, of the display the app is on now. */
    private val displayRotation: () -> Int,
    private val report: Report,
) {
    fun interface Report {
        fun send(
            method: String,
            arguments: Map<String, Any?>,
        )
    }

    val id: Long = request.id

    private val handler = Handler(Looper.getMainLooper())

    private val main = Executor { handler.post(it) }

    /** Its messages are dropped with the session. */
    private val clock = Handler(Looper.getMainLooper())

    private val lifecycle = SessionLifecycle()

    private val texture = PreviewTexture(textures, main, ::pictureChanged)

    /** Frames the camera delivered, counted on a thread of its own. */
    private val delivered = AtomicInteger()

    /** Of the lens across the long side of its picture at zoom 1, null where unknown. */
    private var lensAngle: Double? = null

    /** Whether the times of the frames count from the boot. Else they leave out the time asleep. */
    private var isOnBootClock = false

    private val senses = Senses(context, handler, ::view)

    private val heat = HeatWatch(context, handler) { if (!isEnding) send("heat", it) }

    private val detectors =
        Detectors(context, handler, DetectorReport(), senses, isFullSize = request.analysis != Analysis.STANDARD)

    private var specs = request.detectors

    private var provider: ProcessCameraProvider? = null

    private var camera: Camera? = null

    private lateinit var preview: Preview

    private lateinit var frames: ImageAnalysis

    private lateinit var photos: ImageCapture

    private lateinit var video: VideoCapture<Recorder>

    private lateinit var viewPort: ViewPort

    /** What is bound while nothing is recorded. */
    private var idleSet: List<UseCase> = emptyList()

    /** What is bound while it records, null when it cannot. */
    private var recordingSet: List<UseCase>? = null

    private var bound: List<UseCase> = emptyList()

    private var opening: MethodChannel.Result? = null

    private var hasFrame = false

    private var isLive = false

    /** Nothing is answered or started any more. */
    private var isEnding = false

    /** Dart closed it, and hears nothing of it any more. */
    private var isDropped = false

    /** Why it was closed from this side, once it is. */
    private var interruptedBy: String? = null

    /** The app is in the background. It may be back before the camera is released. */
    private var isAway = false

    private var isReleasing = false

    /** The camera is free. */
    private var isFree = false

    private val onFree = mutableListOf<() -> Unit>()

    private var lastError: CameraState.StateError? = null

    /** Whether [lost] is on its way. */
    private var isGone = false

    private var capturing: MethodChannel.Result? = null

    private var recording: VideoRecording? = null

    private var starting: MethodChannel.Result? = null

    private var stopping: MethodChannel.Result? = null

    /** Waits for the recording to end. */
    private var afterRecording: (() -> Unit)? = null

    private var isFocusLocked = false

    private var focus = Spot(0.5, 0.5)

    private val cameraManager = context.getSystemService(CameraManager::class.java)

    private val displayManager = context.getSystemService(DisplayManager::class.java)

    private var availability: CameraManager.AvailabilityCallback? = null

    private val cameraChanged = Observer(::cameraChanged)

    private val lost = Runnable { lose(reasonOf(lastError) ?: if (lastError == null) "inUse" else "failed") }

    private val displays =
        object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) = Unit

            override fun onDisplayRemoved(displayId: Int) = Unit

            override fun onDisplayChanged(displayId: Int) = turn()
        }

    // ---------------------------------------------------------------------------
    // Opening
    // ---------------------------------------------------------------------------

    /** Answers [result] with the picture once the first frame is there. */
    fun open(result: MethodChannel.Result) {
        opening = result
        withProvider(context, main) { provider, error ->
            when {
                isEnding -> Unit
                provider != null -> bind(provider)
                hasCamera(context) -> failOpening("failed", "CameraX did not start: ${error?.cause}")
                else -> failOpening("noCamera", "This device has no camera.")
            }
        }
    }

    private fun bind(provider: ProcessCameraProvider) {
        val infos = provider.availableCameraInfos
        val info =
            if (request.cameraId != null) {
                infos.firstOrNull { it.id == request.cameraId }
            } else {
                // A device without that side uses the camera it has, as on Apple.
                infos.firstOrNull { it.lens == request.lens } ?: infos.firstOrNull()
            }
        if (info == null) return failOpening("noCamera", "This device has no such camera.")

        this.provider = provider
        texture.display = displayRotation()
        texture.isFront = info.lens == "front"
        makeUseCases(info)

        try {
            bindLargest(info)
        } catch (error: IllegalArgumentException) {
            return failOpening("failed", "The camera refused the use cases: ${error.message}")
        } catch (error: IllegalStateException) {
            return failOpening("failed", "The camera could not be bound: ${error.message}")
        }
        displayManager.registerDisplayListener(displays, handler)
        // Not before: the first start of CameraX alone takes seconds on a slow device.
        clock.postDelayed({ lose("failed") }, OPEN_LIMIT_MS)
        lifecycle.start()
        info.cameraState.observeForever(cameraChanged)
    }

    private fun makeUseCases(info: CameraInfo) {
        val rotation = texture.display
        val resolution = request.resolution

        preview =
            Preview
                .Builder()
                .setResolutionSelector(selectorOf(closestTo(resolution.video)))
                .setMirrorMode(texture.mirrorMode)
                .setTargetRotation(rotation)
                .also(::countFrames)
                .build()
        preview.setSurfaceProvider(main, texture)
        lensAngle = angleOf(info)
        isOnBootClock = isOnBootClock(info)

        photos =
            ImageCapture
                .Builder()
                .setResolutionSelector(selectorOf(resolution.photo))
                .setJpegQuality(SOURCE_QUALITY)
                .setTargetRotation(rotation)
                .build()

        val recorder =
            Recorder
                .Builder()
                .setAspectRatio(AspectRatio.RATIO_4_3)
                .setQualitySelector(
                    QualitySelector.fromOrderedList(
                        resolution.qualities,
                        FallbackStrategy.lowerQualityOrHigherThan(Quality.SD),
                    ),
                ).build()
        video = VideoCapture.Builder(recorder).setTargetRotation(rotation).build()

        val isOnItsSide = info.getSensorRotationDegrees(rotation) % 180 != 0
        viewPort = ViewPort.Builder(if (isOnItsSide) Rational(3, 4) else Rational(4, 3), rotation).build()
    }

    /** Binds with the largest frames that this camera takes. Throws what CameraX throws for the smallest. */
    private fun bindLargest(info: CameraInfo) {
        val sizes = request.analysis.sizes(request.resolution.video)
        for (size in sizes) {
            frames =
                ImageAnalysis
                    .Builder()
                    .setResolutionSelector(selectorOf(closestTo(size)))
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .setTargetRotation(texture.display)
                    .build()
            // Also without a detector, until the first frame.
            frames.setAnalyzer(analysis, detectors)
            planUseCases(info)
            try {
                return bindOnly(idleSet, info)
            } catch (error: IllegalArgumentException) {
                if (size == sizes.last()) throw error
            }
        }
    }

    /** The analysed frames are fewer while a detector holds one, so the camera itself is asked. */
    @OptIn(ExperimentalCamera2Interop::class)
    private fun countFrames(builder: Preview.Builder) {
        Camera2Interop.Extender(builder).setSessionCaptureCallback(
            object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureCompleted(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    result: TotalCaptureResult,
                ) {
                    delivered.incrementAndGet()
                }
            },
        )
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun angleOf(info: CameraInfo): Double? {
        val camera = Camera2CameraInfo.from(info)
        val size = camera.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
        val pixels = camera.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
        val active = camera.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        val focal = camera.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
        if (size == null || pixels == null || active == null || focal == null || focal.isEmpty()) return null

        val width = size.width * active.width() / pixels.width
        val height = size.height * active.height() / pixels.height
        // The frames are 4:3, which a wider or a taller sensor is cut to.
        val long = minOf(maxOf(width, height), minOf(width, height) * 4 / 3)

        return Math.toDegrees(2 * atan(long / 2.0 / focal.first()))
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun isOnBootClock(info: CameraInfo): Boolean =
        Camera2CameraInfo.from(info).getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE) ==
            CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE_REALTIME

    private fun view(): Senses.View {
        val placement = texture.placement

        return Senses.View(
            quarterTurns = displayRotation(),
            isFront = texture.isFront,
            angle = lensAngle,
            zoom = (camera?.cameraInfo?.zoomState?.value?.zoomRatio ?: 1f).toDouble(),
            width = placement?.width ?: 3,
            height = placement?.height ?: 4,
            frames = delivered.get(),
            isOnBootClock = isOnBootClock,
        )
    }

    private fun selectorOf(strategy: ResolutionStrategy): ResolutionSelector =
        ResolutionSelector
            .Builder()
            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
            .setResolutionStrategy(strategy)
            .build()

    /** Asks CameraX what this camera can do at once: everything, or a recording in place of the frames. */
    private fun planUseCases(info: CameraInfo) {
        idleSet = listOf(preview, frames, photos)
        if (!request.hasVideo) return

        recordingSet =
            listOf(idleSet + video, listOf(preview, photos, video), listOf(preview, video)).firstOrNull {
                info.isSessionConfigSupported(SessionConfig.Builder(it).setViewPort(viewPort).build())
            }
        recordingSet?.takeIf { frames in it }?.let { idleSet = it }
    }

    /** Throws what CameraX throws when [useCases] do not fit. */
    private fun bindOnly(
        useCases: List<UseCase>,
        info: CameraInfo,
    ) {
        val provider = provider!!
        provider.unbind(*(bound - useCases.toSet()).toTypedArray())
        // Before the call: one that throws may leave some of them bound.
        bound = useCases
        val group = UseCaseGroup.Builder().setViewPort(viewPort)
        useCases.forEach(group::addUseCase)
        camera = provider.bindToLifecycle(lifecycle, info.cameraSelector, group.build())
    }

    private fun pictureChanged(placement: Placement) {
        detectors.shared = placement.shared
        if (isLive) send("picture", placement.toMap()) else answerOpening()
    }

    /** Both the first frame and the place of the picture are needed, in either order. */
    private fun answerOpening() {
        val placement = texture.placement ?: return
        val info = camera?.cameraInfo ?: return
        val result = opening ?: return
        if (!hasFrame) return

        opening = null
        isLive = true
        clock.removeCallbacksAndMessages(null)
        result.success(
            placement.toMap() +
                mapOf(
                    "textureId" to texture.id,
                    "cameraId" to info.id,
                    "lens" to info.lens,
                    "abilities" to abilitiesOf(info),
                ),
        )
        setDetectors(specs)
        heat.start()
    }

    private fun Placement.toMap(): Map<String, Any?> =
        mapOf(
            "width" to width,
            "height" to height,
            "quarterTurns" to quarterTurns,
            "mirrored" to isMirrored,
        ) + analysisSize()

    /** Of the analysed frames as they became, upright. Empty while a recording has their place. */
    private fun analysisSize(): Map<String, Any?> {
        val info = frames.resolutionInfo ?: return emptyMap()
        val size = info.resolution
        val isOnItsSide = info.rotationDegrees % 180 != 0

        return mapOf(
            "analysisWidth" to if (isOnItsSide) size.height else size.width,
            "analysisHeight" to if (isOnItsSide) size.width else size.height,
        )
    }

    private fun abilitiesOf(info: CameraInfo): Map<String, Any?> {
        val zoom = info.zoomState.value
        val exposure = info.exposureState
        val step = exposure.exposureCompensationStep.toDouble()
        val canFocus = info.isFocusMeteringSupported(meteringOf(focus, isLocked = false))

        return mapOf(
            "torch" to info.hasFlashUnit(),
            "flash" to info.hasFlashUnit(),
            "focusPoint" to canFocus,
            "focusLock" to canFocus,
            "video" to (recordingSet != null),
            "minZoom" to (zoom?.minZoomRatio ?: 1f).toDouble(),
            "maxZoom" to (zoom?.maxZoomRatio ?: 1f).toDouble(),
            "minExposure" to exposure.exposureCompensationRange.lower * step,
            "maxExposure" to exposure.exposureCompensationRange.upper * step,
        )
    }

    private fun failOpening(
        code: String,
        message: String,
    ) {
        val result = opening
        opening = null
        // The camera is free before Dart hears of it.
        end { result?.error(code, message, null) }
    }

    // ---------------------------------------------------------------------------
    // Losing the camera, and closing it
    // ---------------------------------------------------------------------------

    private fun reasonOf(error: CameraState.StateError?): String? =
        when (error?.code) {
            // CameraX tries again by itself.
            null, CameraState.ERROR_OTHER_RECOVERABLE_ERROR -> null
            CameraState.ERROR_CAMERA_IN_USE, CameraState.ERROR_MAX_CAMERAS_IN_USE -> "inUse"
            CameraState.ERROR_CAMERA_REMOVED -> "disconnected"
            else -> "failed"
        }

    private fun cameraChanged(state: CameraState) {
        if (isEnding) return

        lastError = state.error
        val reason = reasonOf(state.error)
        when {
            reason != null && (isLive || reason != "inUse") -> lose(reason)
            state.type == CameraState.Type.OPEN -> {
                isGone = false
                clock.removeCallbacks(lost)
            }
            // While it opens, another app may just be letting go of it.
            (isLive || reason != null) && !isGone -> {
                isGone = true
                clock.postDelayed(lost, GONE_LIMIT_MS)
            }
        }
    }

    private fun lose(reason: String) {
        if (opening == null) return interrupt(reason)

        failOpening(
            when (reason) {
                "inUse", "failed" -> reason
                "disconnected" -> "noCamera"
                else -> "interrupted"
            },
            "The camera did not open: $reason, error ${lastError?.code}",
        )
    }

    /** Closes the camera and then reports [reason]. A recording that runs is finished and reported before. */
    fun interrupt(reason: String) {
        if (reason == "background") isAway = true
        if (isEnding) return
        if (opening != null) return lose(reason)

        isEnding = true
        clock.removeCallbacksAndMessages(null)
        val release = {
            release {
                if (!isDropped) {
                    interruptedBy = reason
                    send("interrupted", mapOf("reason" to reason))
                    if (reason == "inUse" || reason == "disconnected") reportWhenAvailable()
                    if (reason == "background" && !isAway) send("resumable", emptyMap())
                }
            }
        }
        if (recording == null) return release()

        afterRecording = release
        if (stopping == null) recording?.stop()
    }

    /** The app is in front again. */
    fun resume() {
        isAway = false
        if (interruptedBy == "background") send("resumable", emptyMap())
    }

    private fun reportWhenAvailable() {
        val id = camera?.cameraInfo?.id ?: return
        watch(id) {
            stopWatching()
            send("resumable", emptyMap())
        }
    }

    /** Closes the camera, drops a recording, and calls [then] once the camera is free. */
    fun end(then: () -> Unit) {
        isEnding = true
        isDropped = true
        opening?.error("interrupted", "The session was closed while it opened.", null)
        opening = null
        dropRecording()
        release(then)
    }

    /** Closes the camera at once, for an engine that goes away. */
    fun endNow() {
        end {}
        stopWatching()
        clock.removeCallbacksAndMessages(null)
        texture.release()
    }

    private fun dropRecording() {
        recording?.discard()
        recording = null
        afterRecording = null
        starting?.error("interrupted", "The session was closed.", null)
        starting = null
        stopping?.error("interrupted", "The session was closed.", null)
        stopping = null
    }

    private fun release(then: () -> Unit) {
        if (isFree) {
            stopWatching()
            return then()
        }
        onFree += then
        if (isReleasing) return

        isReleasing = true
        clock.removeCallbacksAndMessages(null)
        capturing?.error("interrupted", "The camera was closed.", null)
        capturing = null
        displayManager.unregisterDisplayListener(displays)
        detectors.close()
        heat.stop()
        val info = camera?.cameraInfo
        if (bound.isNotEmpty()) {
            info?.cameraState?.removeObserver(cameraChanged)
            frames.clearAnalyzer()
            provider?.unbind(*bound.toTypedArray())
        }
        lifecycle.end()

        val finish = {
            stopWatching()
            clock.removeCallbacksAndMessages(null)
            isFree = true
            texture.release()
            onFree.forEach { it() }
            onFree.clear()
        }
        // CameraX says closed before the device is. A camera that somebody else
        // took, or that was unplugged, is closed and does not become available.
        if (info == null || reasonOf(lastError) in setOf("inUse", "disconnected")) return finish()

        clock.postDelayed(finish, RELEASE_LIMIT_MS)
        watch(info.id, finish)
    }

    /** Calls [onAvailable] when nobody has the camera [id] open, also when that is so now. */
    private fun watch(
        id: String,
        onAvailable: () -> Unit,
    ) {
        val callback =
            object : CameraManager.AvailabilityCallback() {
                override fun onCameraAvailable(cameraId: String) {
                    if (cameraId == id && availability === this) onAvailable()
                }
            }
        availability = callback
        cameraManager.registerAvailabilityCallback(callback, handler)
    }

    private fun stopWatching() {
        availability?.let(cameraManager::unregisterAvailabilityCallback)
        availability = null
    }

    private fun send(
        method: String,
        arguments: Map<String, Any?>,
    ) = report.send(method, mapOf("id" to id) + arguments)

    // ---------------------------------------------------------------------------
    // Detectors and rotation
    // ---------------------------------------------------------------------------

    fun setDetectors(specs: List<DetectorSpec>) {
        this.specs = specs
        // Dart hears of a detector only once the picture is there.
        if (!isLive || isEnding) return

        detectors.set(specs)
        // Without an analyser CameraX sends the frames nowhere.
        if (detectors.isEmpty) frames.clearAnalyzer() else frames.setAnalyzer(analysis, detectors)
    }

    private inner class DetectorReport : Detectors.Report {
        override fun firstFrame() {
            hasFrame = true
            answerOpening()
        }

        override fun result(result: Map<String, Any?>) = pass("result", result)

        override fun frame(frame: Map<String, Any?>) = pass("frame", frame)

        override fun detector(
            key: String,
            reason: String?,
        ) = pass("detector", mapOf("detector" to key, "reason" to reason))

        private fun pass(
            method: String,
            arguments: Map<String, Any?>,
        ) {
            if (!isEnding) send(method, arguments)
        }
    }

    private fun turn() {
        val rotation = displayRotation()
        if (isEnding || rotation == texture.display) return

        texture.display = rotation
        preview.targetRotation = rotation
        frames.targetRotation = rotation
        photos.targetRotation = rotation
        // A recording keeps the turn it started with.
        if (recording == null) video.targetRotation = rotation
    }

    // ---------------------------------------------------------------------------
    // Controls
    // ---------------------------------------------------------------------------

    fun set(
        changes: Map<String, Any?>,
        result: MethodChannel.Result,
    ) {
        val camera = camera
        if (camera == null || !isLive || isEnding) return result.interrupted()

        val info = camera.cameraInfo
        val control = camera.cameraControl
        val torch = changes["torch"] as Boolean?
        val zoom = (changes["zoom"] as Number?)?.toFloat()
        val exposure = (changes["exposure"] as Number?)?.toDouble()
        val point = (changes["focus"] as Map<*, *>?)?.let { Spot(it.number("x"), it.number("y")) }
        val isLocked = changes["focusLocked"] as Boolean?

        // 1. All or nothing, so that Dart knows what holds.
        val refused =
            when {
                torch == true && !info.hasFlashUnit() -> "torch"
                exposure != null && !info.exposureState.isExposureCompensationSupported -> "exposure"
                (point != null || isLocked == true) &&
                    !info.isFocusMeteringSupported(meteringOf(point ?: focus, isLocked == true)) -> "focus"
                else -> null
            }
        if (refused != null) return result.error("unsupported", "This camera has no $refused.", null)

        // 2. What CameraX is asked for and does not finish was replaced by a
        // later change, or the camera is lost, which is reported by itself.
        if (torch != null && info.hasFlashUnit()) control.enableTorch(torch)
        if (zoom != null) {
            val range = info.zoomState.value
            control.setZoomRatio(zoom.coerceIn(range?.minZoomRatio ?: 1f, range?.maxZoomRatio ?: 1f))
        }
        if (exposure != null) {
            val state = info.exposureState
            val steps = (exposure / state.exposureCompensationStep.toDouble()).roundToInt()
            control.setExposureCompensationIndex(state.exposureCompensationRange.clamp(steps))
        }
        if (point != null || isLocked != null) {
            focus = point ?: focus
            isFocusLocked = isLocked ?: isFocusLocked
            if (point == null && !isFocusLocked) {
                control.cancelFocusAndMetering()
            } else {
                control.startFocusAndMetering(meteringOf(focus, isFocusLocked))
            }
        }
        result.success(null)
    }

    /** Measures at [spot] of the picture for some seconds or, [isLocked], until told otherwise. */
    private fun meteringOf(
        spot: Spot,
        isLocked: Boolean,
    ): FocusMeteringAction {
        val place = spot.turned(-(texture.placement?.bufferTurns ?: 0))
        val point =
            SurfaceOrientedMeteringPointFactory(1f, 1f, preview).createPoint(place.x.toFloat(), place.y.toFloat())
        val action = FocusMeteringAction.Builder(point)

        return if (isLocked) action.disableAutoCancel().build() else action.build()
    }

    // ---------------------------------------------------------------------------
    // Photos
    // ---------------------------------------------------------------------------

    /** Answers with a photo of [crop], a part of the picture, or of all of it. */
    fun capture(
        crop: Box?,
        maxSide: Int?,
        quality: Int,
        flash: String,
        isMirrored: Boolean,
        result: MethodChannel.Result,
    ) {
        if (!isLive || isEnding) return result.interrupted()
        if (capturing != null) return result.error("busy", "A photo is being taken.", null)
        if (photos !in bound) {
            return result.error("unsupported", "This camera takes no photo while it records.", null)
        }
        if (flash == "on" && camera?.cameraInfo?.hasFlashUnit() != true) {
            return result.error("unsupported", "This camera has no flash.", null)
        }

        capturing = result
        // The photo's field of view is what the use cases share, which may be a
        // part of the picture. Its buffer has a little more, up to its edge.
        val part = (crop ?: Box.WHOLE).relativeTo(detectors.shared)
        photos.flashMode =
            when (flash) {
                "on" -> ImageCapture.FLASH_MODE_ON
                "auto" -> ImageCapture.FLASH_MODE_AUTO
                else -> ImageCapture.FLASH_MODE_OFF
            }
        photos.takePicture(
            work,
            object : ImageCapture.OnImageCapturedCallback() {
                override fun onCaptureSuccess(image: ImageProxy) {
                    try {
                        val photo = image.use { store(it, part, maxSide, quality, isMirrored) }
                        main.execute { answer(result, photo) }
                    } catch (error: IOException) {
                        main.execute { fail(result, "failed", error) }
                    } catch (error: OutOfMemoryError) {
                        main.execute { fail(result, "failed", error) }
                    }
                }

                override fun onError(exception: ImageCaptureException) {
                    val isClosed = exception.imageCaptureError == ImageCapture.ERROR_CAMERA_CLOSED
                    main.execute { fail(result, if (isClosed) "interrupted" else "failed", exception) }
                }

                private fun answer(
                    result: MethodChannel.Result,
                    photo: Photo,
                ) {
                    if (capturing !== result) {
                        photo.file.delete()
                        return
                    }

                    capturing = null
                    result.success(mapOf("path" to photo.file.path, "width" to photo.width, "height" to photo.height))
                }

                private fun fail(
                    result: MethodChannel.Result,
                    code: String,
                    error: Throwable,
                ) {
                    if (capturing !== result) return

                    capturing = null
                    result.error(code, "The photo failed: ${error.message}", null)
                }
            },
        )
    }

    private class Photo(
        val file: File,
        val width: Int,
        val height: Int,
    )

    private fun store(
        image: ImageProxy,
        part: Box,
        maxSide: Int?,
        quality: Int,
        isMirrored: Boolean,
    ): Photo {
        val turns = image.imageInfo.rotationDegrees / 90
        val cut = part.turned(-turns).within(image.crop()).clamped()
        val buffer = image.planes[0].buffer
        val jpeg = ByteArray(buffer.remaining()).also(buffer::get)
        val photo = decode(jpeg, cut, maxSide).cut(cut, turns, maxSide, isMirrored)
        val file = files.photo()
        file.outputStream().use { photo.compress(Bitmap.CompressFormat.JPEG, quality, it) }

        return Photo(file, photo.width, photo.height)
    }

    // ---------------------------------------------------------------------------
    // Video
    // ---------------------------------------------------------------------------

    /** Answers once it writes. */
    fun startRecording(
        hasAudio: Boolean,
        maxDurationMs: Long?,
        result: MethodChannel.Result,
    ) {
        if (!isLive || isEnding) return result.interrupted()
        if (recording != null) return result.error("busy", "A recording runs.", null)
        val useCases = recordingSet ?: return result.error("unsupported", "This session records no video.", null)

        if (useCases != idleSet) {
            if (frames !in useCases) detectors.pause()
            try {
                bindOnly(useCases, camera!!.cameraInfo)
            } catch (error: IllegalArgumentException) {
                bindIdle()
                return result.error("failed", "The camera refused to record: ${error.message}", null)
            }
        }
        val recording = VideoRecording(files, work, main, RecordingReport())
        try {
            recording.start(context, video.output, hasAudio, maxDurationMs)
        } catch (error: SecurityException) {
            if (useCases != idleSet) bindIdle()
            return result.error("microphoneDenied", "The app may not use the microphone.", null)
        }
        starting = result
        this.recording = recording
    }

    fun stopRecording(result: MethodChannel.Result) {
        if (stopping != null) return result.error("busy", "The recording is being finished.", null)
        val recording = recording ?: return result.error("failed", "Nothing is recorded.", null)

        stopping = result
        recording.stop()
    }

    private inner class RecordingReport : VideoRecording.Report {
        override fun started() {
            starting?.success(null)
            starting = null
        }

        override fun ended(
            video: Map<String, Any?>?,
            isAtLimit: Boolean,
        ) {
            val start = starting
            val stop = stopping
            starting = null
            stopping = null
            recording = null
            // Both wait when the stop came before the first frame.
            if (isEnding) start?.interrupted() else start?.error("failed", "The recording did not start.", null)
            when {
                stop != null && video != null -> stop.success(video)
                stop != null -> stop.error("failed", "The recording left no playable file.", null)
                start == null -> {
                    val nothing = mapOf("path" to null, "width" to 0, "height" to 0, "duration" to 0)
                    send("recorded", (video ?: nothing) + ("reason" to if (isAtLimit) "maxDuration" else "interrupted"))
                }
            }

            afterRecording?.let {
                afterRecording = null
                return it()
            }
            if (recordingSet != idleSet) bindIdle()
            this@CameraSession.video.targetRotation = texture.display
        }
    }

    private fun bindIdle() {
        // They were bound together before, so only a lost camera refuses them.
        try {
            bindOnly(idleSet, camera!!.cameraInfo)
        } catch (error: IllegalArgumentException) {
            return lose(reasonOf(lastError) ?: "failed")
        }
        detectors.resume()
    }
}

private fun MethodChannel.Result.interrupted() = error("interrupted", "The camera is closed.", null)

internal fun Map<*, *>.number(key: String): Double = (this[key] as Number).toDouble()

private class SessionLifecycle : LifecycleOwner {
    private val registry = LifecycleRegistry(this)

    override val lifecycle: Lifecycle get() = registry

    fun start() {
        registry.currentState = Lifecycle.State.RESUMED
    }

    fun end() {
        // One that never started cannot be destroyed.
        if (registry.currentState == Lifecycle.State.INITIALIZED) registry.currentState = Lifecycle.State.CREATED
        registry.currentState = Lifecycle.State.DESTROYED
    }
}
