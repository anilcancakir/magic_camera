package com.anilcancakir.magic_camera

import androidx.camera.core.MirrorMode
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executor

/**
 * The picture, on a texture of Flutter.
 *
 * Flutter draws it in one of two ways. An `ImageReader` shows the buffer as the
 * sensor wrote it. A `SurfaceTexture` ([SurfaceProducer.handlesCropAndRotation])
 * also applies the camera's own transform, which makes the picture upright for
 * a display that is not turned, and mirrors a front camera.
 */
internal class PreviewTexture(
    textures: TextureRegistry,
    private val main: Executor,
    private val onPlaced: (Placement) -> Unit,
) : Preview.SurfaceProvider {
    private val producer = textures.createSurfaceProducer()

    private var isReleased = false

    val id: Long get() = producer.id()

    /** One of `Surface.ROTATION_0` to `ROTATION_270`, set before the preview gets it. */
    var display = 0

    var isFront = false

    /** Null until the camera told how its buffer lies. */
    var placement: Placement? = null
        private set

    /**
     * An `ImageReader` never shows the camera's mirroring, so CameraX must not
     * mirror either where it copies the buffer.
     */
    val mirrorMode: Int
        get() =
            if (producer.handlesCropAndRotation()) MirrorMode.MIRROR_MODE_ON_FRONT_ONLY else MirrorMode.MIRROR_MODE_OFF

    override fun onSurfaceRequested(request: SurfaceRequest) {
        if (isReleased) {
            request.willNotProvideSurface()
            return
        }

        producer.setSize(request.resolution.width, request.resolution.height)
        producer.setCallback(
            object : TextureRegistry.SurfaceProducer.Callback {
                // CameraX answers with a new request, which gets a new surface.
                override fun onSurfaceCleanup() {
                    request.invalidate()
                }
            },
        )
        request.setTransformationInfoListener(main) { place(request, it) }

        // CameraX may still hold the surface of the request before.
        val surface = producer.forcedNewSurface
        request.provideSurface(surface, main) { surface.release() }
    }

    private fun place(
        request: SurfaceRequest,
        info: SurfaceRequest.TransformationInfo,
    ) {
        if (isReleased) return

        val crop = info.cropRect
        val size = request.resolution
        val placed =
            Placement.of(
                size.width,
                size.height,
                Box.ofPixels(crop.left, crop.top, crop.right, crop.bottom, size.width, size.height),
                info.rotationDegrees,
                isTurnedByCamera = producer.handlesCropAndRotation() && info.hasCameraTransform(),
                display = display,
                isMirrored = producer.handlesCropAndRotation() && isFront,
            )
        if (placed == placement) return

        placement = placed
        onPlaced(placed)
    }

    fun release() {
        if (isReleased) return

        isReleased = true
        producer.setCallback(null)
        producer.release()
    }
}
