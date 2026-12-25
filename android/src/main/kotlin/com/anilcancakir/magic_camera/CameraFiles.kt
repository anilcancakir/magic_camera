package com.anilcancakir.magic_camera

import android.content.Context
import java.io.File
import java.io.IOException
import java.util.UUID

/** The files of the camera, in the app's cache directory. */
internal class CameraFiles(
    context: Context,
) {
    private val finished = File(context.cacheDir, "magic_camera")

    /** Apart from the finished ones, so that those a killed app left are found. */
    private val unfinished = File(finished, "unfinished")

    fun photo(): File = File(finished.made(), "photo_${UUID.randomUUID()}.jpg")

    fun recording(): File = File(unfinished.made(), "video_${UUID.randomUUID()}.mp4")

    /** Moves a [recording] to the finished files. */
    fun finish(recording: File): File {
        val file = File(finished, recording.name)
        if (!recording.renameTo(file)) throw IOException("The recording could not be moved.")

        return file
    }

    fun deleteUnfinished() {
        unfinished.deleteRecursively()
    }

    private fun File.made(): File = apply { mkdirs() }
}
