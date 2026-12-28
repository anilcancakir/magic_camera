package com.anilcancakir.magic_camera

import android.app.Activity
import android.app.Application
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Display
import androidx.camera.lifecycle.ProcessCameraProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.io.IOException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Camera's Android half, on the `magic_camera` channel.
 *
 * It opens one camera at a time and reports what it sees, each time with the
 * id of the session. What a result means is decided in Dart.
 */
class MagicCameraPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel

    private lateinit var context: Context

    private lateinit var textures: TextureRegistry

    private lateinit var permissions: Permissions

    private lateinit var files: CameraFiles

    private val handler = Handler(Looper.getMainLooper())

    private val main = Executor { handler.post(it) }

    private val analysis = singleThread("magic_camera analysis")

    private val work = singleThread("magic_camera work")

    /** Apart from [work]: a model that loads would hold up the photos and videos of a session. */
    private val reads = singleThread("magic_camera reads")

    /** Its own too: a pin behind a stored photo would come after its frame was forgotten. */
    private val pins = singleThread("magic_camera pins")

    private var activity: Activity? = null

    private var current: CameraSession? = null

    /** The last session, until its camera is free. */
    private var closing: CameraSession? = null

    /** An `open` that waits for the last camera to close, or for the person's answer. */
    private var waiting: Waiting? = null

    private class Waiting(
        val request: OpenRequest,
        val result: MethodChannel.Result,
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        textures = binding.textureRegistry
        permissions = Permissions(context)
        files = CameraFiles(context)
        channel = MethodChannel(binding.binaryMessenger, "magic_camera")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        waiting = null
        val session = current ?: closing
        current = null
        session?.endNow()
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "reset" ->
                close {
                    FrameMemories.clear()
                    files.deleteUnfinished()
                    result.success(null)
                }
            "cameras" -> cameras(result)
            "device" -> result.success(describeDevice(context))
            "permission" -> permission(call, result)
            "open" -> open(call, result)
            "close" -> {
                val id = call.id
                if (current?.id == id || waiting?.request?.id == id) {
                    close { result.success(null) }
                } else {
                    result.success(null)
                }
            }
            "setDetectors" -> {
                sessionOf(call)?.setDetectors(call.detectors)
                result.success(null)
            }
            "pin" -> {
                val key = call.argument<Number>("follow")!!.toLong()
                val frames = call.argument<List<Number>>("frames")!!.map { it.toLong() }
                // A frame may be linking right now, which the main thread must not wait for.
                pins.execute { FrameMemories.of(key).pin(frames) }
                result.success(null)
            }
            "set" -> sessionOf(call, result)?.set(call.arguments()!!, result)
            "capture" -> capture(call, result)
            "startRecording" -> startRecording(call, result)
            "stopRecording" -> sessionOf(call, result)?.stopRecording(result)
            "read" -> read(call, result)
            else -> result.notImplemented()
        }
    }

    private val MethodCall.id: Long get() = argument<Number>("id")!!.toLong()

    private val MethodCall.detectors: List<DetectorSpec>
        get() = DetectorSpec.listOf(argument("detectors")!!)

    private fun sessionOf(call: MethodCall): CameraSession? = current?.takeIf { it.id == call.id }

    /** Null when [call] is not for the current session, which [result] is then told. */
    private fun sessionOf(
        call: MethodCall,
        result: MethodChannel.Result,
    ): CameraSession? {
        val session = sessionOf(call)
        if (session == null) result.error("interrupted", "The session is not the current one.", null)

        return session
    }

    // ---------------------------------------------------------------------------
    // Cameras and permissions
    // ---------------------------------------------------------------------------

    private fun cameras(result: MethodChannel.Result) =
        withProvider(context, main) { provider: ProcessCameraProvider?, error ->
            when {
                provider != null -> result.success(provider.describe())
                hasCamera(context) -> result.error("failed", "CameraX did not start: ${error?.cause}", null)
                else -> result.success(emptyList<Any>())
            }
        }

    private fun permission(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val kind = PermissionKind.valueOf(call.argument<String>("kind")!!.uppercase())
        if (call.argument<Boolean>("ask")!!) {
            permissions.ask(kind, result::success)
        } else {
            result.success(permissions.status(kind))
        }
    }

    // ---------------------------------------------------------------------------
    // The session
    // ---------------------------------------------------------------------------

    private fun open(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val request =
            OpenRequest(
                id = call.id,
                cameraId = call.argument("cameraId"),
                lens = call.argument("lens")!!,
                resolution = Resolution.valueOf(call.argument<String>("resolution")!!.uppercase()),
                detectors = call.detectors,
                hasVideo = call.argument("video")!!,
            )
        val opening = Waiting(request, result)

        // 1. One camera at a time.
        giveUpWaiting()
        waiting = opening
        free {
            // 2. The person, who may take long: the open may be closed meanwhile.
            if (waiting === opening) {
                permissions.ask(PermissionKind.CAMERA) { answer -> if (waiting === opening) start(opening, answer) }
            }
        }
    }

    private fun start(
        opening: Waiting,
        permission: String,
    ) {
        waiting = null
        val result = opening.result
        when (permission) {
            "granted" -> Unit
            "denied" -> return result.error("denied", "The camera permission was refused.", null)
            else -> return result.error("interrupted", "The question for the permission was cancelled.", null)
        }

        lateinit var session: CameraSession
        session =
            CameraSession(context, textures, opening.request, files, analysis, work, ::displayRotation) {
                method,
                arguments,
                ->
                if (current === session) channel.invokeMethod(method, arguments)
            }
        current = session
        session.open(result)
    }

    /** Closes the camera, or gives up opening it, and calls [then] once it is free. */
    private fun close(then: () -> Unit) {
        giveUpWaiting()
        free(then)
    }

    private fun giveUpWaiting() {
        waiting?.result?.error("interrupted", "The session was closed while it opened.", null)
        waiting = null
    }

    private fun free(then: () -> Unit) {
        val session = current ?: closing ?: return then()
        current = null
        closing = session
        session.end {
            if (closing === session) closing = null
            then()
        }
    }

    private fun displayRotation(): Int {
        val id = activity?.window?.decorView?.display?.displayId ?: Display.DEFAULT_DISPLAY

        return context.getSystemService(DisplayManager::class.java).getDisplay(id)?.rotation ?: 0
    }

    private fun capture(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val crop =
            call.argument<Map<String, Any?>>("crop")?.let {
                val left = it.number("left")
                val top = it.number("top")
                Box(left, top, left + it.number("width"), top + it.number("height"))
            }
        sessionOf(call, result)?.capture(
            crop,
            maxSide = call.argument("maxSide"),
            quality = call.argument("quality")!!,
            flash = call.argument("flash")!!,
            isMirrored = call.argument("mirror")!!,
            result = result,
        )
    }

    private fun startRecording(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val session = sessionOf(call, result) ?: return
        val hasAudio = call.argument<Boolean>("audio")!!
        if (hasAudio && !permissions.isGranted(PermissionKind.MICROPHONE)) {
            return result.error("microphoneDenied", "The app may not use the microphone.", null)
        }

        session.startRecording(hasAudio, call.argument<Number>("maxDuration")?.toLong(), result)
    }

    // ---------------------------------------------------------------------------
    // Stored photos
    // ---------------------------------------------------------------------------

    /** Reads a photo with one detector after the other. */
    private fun read(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val specs = call.detectors.filter { it.kind != DetectorKind.FRAMES && it.kind != DetectorKind.SIGNALS }
        val path = call.argument<String>("path")
        val bytes = call.argument<ByteArray>("bytes")
        reads.execute {
            try {
                val photo = Picture.Photo(decodePhoto(bytes ?: File(path!!).readBytes()))
                val readings = specs.map { read(photo, it) }
                main.execute { result.success(readings) }
            } catch (error: IOException) {
                main.execute { result.error("failed", "The photo could not be read: ${error.javaClass.name}", null) }
            }
        }
    }

    private fun read(
        photo: Picture,
        spec: DetectorSpec,
    ): Map<String, Any?> {
        if (!spec.kind.isAvailable) return mapOf("detector" to spec.key, "reason" to "missingLibrary")

        val reading =
            try {
                val answer = CompletableFuture<Reading>()
                val readers = if (spec.kind == DetectorKind.OBJECTS) Readers.objects else Readers.shared
                readers.use(spec, { readerOf(context, spec) }, { answer.complete(it) }) { reader, done ->
                    reader.read(photo, done)
                }
                answer.get()
            } catch (error: IOException) {
                Reading.Failed(error)
            } catch (error: RuntimeException) {
                Reading.Failed(error)
            }

        return when (reading) {
            is Reading.Failed -> mapOf("detector" to spec.key, "reason" to "modelFailed")
            else -> reading.toMap(spec.key) { it }
        }
    }

    // ---------------------------------------------------------------------------
    // The activity
    // ---------------------------------------------------------------------------

    /** Android takes the camera from an app in the background, some time after it left. */
    private val visibility =
        object : Application.ActivityLifecycleCallbacks {
            override fun onActivityStarted(activity: Activity) {
                if (activity === this@MagicCameraPlugin.activity) current?.resume()
            }

            override fun onActivityStopped(activity: Activity) {
                // One that is made anew, for a rotation, is back at once.
                if (activity === this@MagicCameraPlugin.activity && !activity.isChangingConfigurations) {
                    current?.interrupt("background")
                }
            }

            override fun onActivityCreated(
                activity: Activity,
                savedInstanceState: Bundle?,
            ) = Unit

            override fun onActivityResumed(activity: Activity) = Unit

            override fun onActivityPaused(activity: Activity) = Unit

            override fun onActivitySaveInstanceState(
                activity: Activity,
                outState: Bundle,
            ) = Unit

            override fun onActivityDestroyed(activity: Activity) = Unit
        }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        permissions.activity = binding
        binding.activity.application.registerActivityLifecycleCallbacks(visibility)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    // The question outlives a rotation: Android hands its answer to the next activity.
    override fun onDetachedFromActivityForConfigChanges() {
        activity?.application?.unregisterActivityLifecycleCallbacks(visibility)
        activity = null
        permissions.activity = null
    }

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        permissions.cancel()
        current?.interrupt("background")
    }
}

/** Runs one task after the other. Its thread ends by itself, so nothing has to shut it down. */
internal fun singleThread(name: String): Executor =
    ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue(), { Thread(it, name) }).apply {
        allowCoreThreadTimeOut(true)
    }
