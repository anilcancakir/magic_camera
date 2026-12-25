package com.anilcancakir.magic_camera

import android.content.Context
import android.content.pm.PackageManager
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.camera2.interop.cameraId
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executor

/** The name of its lens in the contract. */
internal val CameraInfo.lens: String
    get() =
        when (lensFacing) {
            CameraSelector.LENS_FACING_FRONT -> "front"
            CameraSelector.LENS_FACING_BACK -> "back"
            else -> "external"
        }

/** The id that `CameraManager` knows it by. */
internal val CameraInfo.id: String
    @OptIn(ExperimentalCamera2Interop::class)
    get() = cameraId

/** Android names no camera, so they are told apart by lens and number. */
internal fun ProcessCameraProvider.describe(): List<Map<String, Any?>> =
    availableCameraInfos.groupBy { it.lens }.flatMap { (lens, infos) ->
        infos.mapIndexed { index, info ->
            val name = "${lens.replaceFirstChar(Char::uppercase)} camera"
            mapOf("id" to info.id, "name" to if (index == 0) name else "$name ${index + 1}", "lens" to lens)
        }
    }

/** Calls [onReady] with CameraX's provider, or with why there is none. */
internal fun withProvider(
    context: Context,
    main: Executor,
    onReady: (ProcessCameraProvider?, ExecutionException?) -> Unit,
) {
    val future = ProcessCameraProvider.getInstance(context)
    future.addListener({
        try {
            onReady(future.get(), null)
        } catch (error: ExecutionException) {
            onReady(null, error)
        }
    }, main)
}

internal fun hasCamera(context: Context): Boolean =
    context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
