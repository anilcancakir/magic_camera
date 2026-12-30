package com.anilcancakir.magic_camera

import android.app.Activity
import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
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
import java.util.concurrent.ThreadFactory
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlin.math.min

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

    /** Apart from [reads]: a code in a stored photo need not wait for a model of objects. */
    private val prepares = singleThread("magic_camera prepares")

    /** Behind everything else: one text takes long, and nobody waits for it. */
    private val texts = singleThread("magic_camera texts", Thread.MIN_PRIORITY)

    /** Its own too: a pin behind a stored photo would come after its frame was forgotten. */
    private val pins = singleThread("magic_camera pins")

    private var activity: Activity? = null
        set(value) {
            field = value
            screen.window = value?.window
        }

    private val screen = ScreenHold()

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
        screen.letGo()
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
                    Pictures.clear()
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
            "prepare" -> prepare(call, result)
            "read" -> read(call, result)
            "keep" -> keep(call, result)
            "render" -> render(call, result)
            "readText" -> readText(call, result)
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
                analysis = Analysis.valueOf(call.argument<String>("analysis")!!.uppercase()),
                keepsScreenOn = call.argument("keepScreenOn")!!,
            )
        val opening = Waiting(request, result)
        if (call.argument<Boolean>("prepareText")!! && request.detectors.any { it.follow != null }) prepareText()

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
                if (current === session) {
                    if (method == "interrupted") screen.letGo()
                    channel.invokeMethod(method, arguments)
                }
            }
        current = session
        session.open(if (opening.request.keepsScreenOn) keepingScreenOn(session, result) else result)
    }

    /** [result], which also keeps the screen on once [session] is live. */
    private fun keepingScreenOn(
        session: CameraSession,
        result: MethodChannel.Result,
    ) = object : MethodChannel.Result by result {
        override fun success(answer: Any?) {
            if (current === session) screen.keepOn()
            result.success(answer)
        }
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
        screen.letGo()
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
        sessionOf(call, result)?.capture(
            crop = call.argument<Map<String, Any?>>("crop")?.toBox(),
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

    /**
     * Loads the models of objects, which [Readers] keeps from then on. One that does not load is
     * left to the camera that opens with it, which reports why.
     */
    private fun prepare(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val specs = call.detectors.filter { it.kind == DetectorKind.OBJECTS && it.kind.isAvailable }
        prepares.execute {
            val blank = Picture.Photo(Bitmap.createBitmap(BLANK_SIDE, BLANK_SIDE, Bitmap.Config.ARGB_8888))
            specs.forEach { readingOf(blank, it) }
            main.execute { result.success(null) }
        }
    }

    /** Reads a photo with one detector after the other. */
    private fun read(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val specs = call.detectors.filter { it.kind.readsPhotos }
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

        return when (val reading = readingOf(photo, spec)) {
            is Reading.Failed -> mapOf("detector" to spec.key, "reason" to "modelFailed")
            else -> reading.toMap(spec.key) { it }
        }
    }

    /** Waits for the reader, so it is not for the main thread. */
    private fun readingOf(
        photo: Picture,
        spec: DetectorSpec,
    ): Reading =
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

    // ---------------------------------------------------------------------------
    // Kept pictures
    // ---------------------------------------------------------------------------

    private fun keep(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val frame = call.argument<Number>("frame")?.toLong()
        val number = call.argument<Number>("as")?.toLong()
        val drop = call.argument<List<Number>>("drop")!!.map { it.toLong() }
        val cuts =
            call.argument<List<Map<String, Any?>>>("crops")!!.map {
                Cut(
                    from = (it["from"] as Number).toLong(),
                    number = (it["as"] as Number).toLong(),
                    area = (it["area"] as Map<*, *>).toBox(),
                    maxSide = (it["maxSide"] as Number).toInt(),
                )
            }
        Pictures.store.keep(frame, number, cuts, drop) { isKept -> main.execute { result.success(isKept) } }
    }

    private fun render(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val request =
            RenderRequest(
                picture = call.argument<Number>("picture")!!.toLong(),
                area = call.argument<Map<String, Any?>>("area")!!.toBox(),
                width = call.argument("width")!!,
                height = call.argument("height")!!,
                pad = call.argument("pad")!!,
                quality = call.argument("quality")!!,
                line = call.argument("line")!!,
                outlines = call.argument("outlines")!!,
                plates = call.argument("plates")!!,
            )
        Pictures.queue.execute {
            val picture = Pictures.store[request.picture]
            if (picture == null) {
                main.execute { result.success(null) }
            } else {
                Pictures.drawings.execute { render(picture, request, result) }
            }
        }
    }

    private fun render(
        picture: KeptPicture,
        request: RenderRequest,
        result: MethodChannel.Result,
    ) {
        try {
            val jpeg = Pictures.render(picture, request)
            main.execute { result.success(jpeg) }
        } catch (error: IOException) {
            main.execute { result.error("failed", "The picture could not be drawn: ${error.message}", null) }
        } catch (error: OutOfMemoryError) {
            main.execute { result.error("failed", "The picture could not be drawn: ${error.message}", null) }
        }
    }

    /** ML Kit's recogniser takes neither expected words nor languages, so `words` and `languages` are not read. */
    private fun readText(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        if (!DetectorKind.TEXT.isAvailable) {
            return result.error("missingLibrary", "The app was built without magic_camera.text.", null)
        }

        val number = call.argument<Number>("picture")!!.toLong()
        val area = call.argument<Map<String, Any?>>("area")!!.toBox()
        Pictures.queue.execute {
            val picture = Pictures.store[number]
            if (picture == null) {
                main.execute { result.success(null) }
            } else {
                texts.execute { readText(picture, area, result) }
            }
        }
    }

    private fun readText(
        picture: KeptPicture,
        area: Box,
        result: MethodChannel.Result,
    ) {
        val reading =
            try {
                val part = picture.decode(area).cut(Box.WHOLE, picture.turns, null, picture.isMirrored)
                // ML Kit refuses a smaller picture, on which no letter can be read either.
                if (min(part.width, part.height) < LEAST_TEXT_SIDE) {
                    Reading.Text(emptyList())
                } else {
                    readingOf(Picture.Photo(part), TEXT)
                }
            } catch (error: IOException) {
                Reading.Failed(error)
            } catch (error: OutOfMemoryError) {
                Reading.Failed(IOException(error))
            }
        main.execute {
            when (reading) {
                is Reading.Text -> result.success(reading.lines.map { it.toMap() })
                is Reading.Failed -> result.error("failed", "The text could not be read: ${reading.cause}", null)
                else -> error("The text recogniser reads text.")
            }
        }
    }

    /** Has the recogniser load with a blank picture, as its first read takes long. */
    private fun prepareText() =
        texts.execute {
            if (!DetectorKind.TEXT.isAvailable) return@execute

            val blank = Bitmap.createBitmap(LEAST_TEXT_SIDE, LEAST_TEXT_SIDE, Bitmap.Config.ARGB_8888)
            val reading = readingOf(Picture.Photo(blank), TEXT)
            // Nobody waits for this one. The first real read tries again and says so.
            if (reading is Reading.Failed) Log.w("magic_camera", "The text recogniser is not ready.", reading.cause)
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

/** ML Kit reads no picture with a shorter side. */
private const val LEAST_TEXT_SIDE = 32

/** Of the picture a model runs on while it is prepared, in pixels. */
private const val BLANK_SIDE = 64

private val TEXT =
    DetectorSpec(
        key = "text",
        kind = DetectorKind.TEXT,
        everyMs = 0,
        formats = null,
        asset = null,
        maxSide = null,
        quality = null,
    )

private fun Map<*, *>.toBox(): Box {
    val left = number("left")
    val top = number("top")

    return Box(left, top, left + number("width"), top + number("height"))
}

private fun TextLine.toMap(): Map<String, Any?> =
    mapOf(
        "text" to text,
        "confidence" to confidence,
    ) + bounds.toMap()

/**
 * Runs one task after the other, on a thread of [priority]. It ends by itself, so nothing has to
 * shut it down.
 */
internal fun singleThread(
    name: String,
    priority: Int = Thread.NORM_PRIORITY,
): Executor {
    val threads = ThreadFactory { task -> Thread(task, name).also { it.priority = priority } }

    return ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue(), threads).apply {
        allowCoreThreadTimeOut(true)
    }
}
