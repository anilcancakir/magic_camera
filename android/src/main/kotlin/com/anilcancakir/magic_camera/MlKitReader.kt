package com.anilcancakir.magic_camera

import com.google.mlkit.vision.interfaces.Detector
import com.google.mlkit.vision.label.ImageLabel

/** Labels under this say nothing, and a classifier has one for everything it knows. */
internal const val LEAST_CONFIDENCE = 0.05f

/** What the ML Kit readers share. Like them, it is loaded only where [DetectorKind.isAvailable]. */
internal abstract class MlKitReader<T>(
    private val client: Detector<T>,
) : Reader {
    protected abstract fun readingOf(
        found: T,
        picture: Picture,
    ): Reading

    override fun read(
        picture: Picture,
        onRead: (Reading) -> Unit,
    ) {
        val task =
            when (picture) {
                is Picture.Frame -> client.process(picture.image, picture.rotationDegrees)
                is Picture.Photo -> client.process(picture.bitmap, 0)
            }
        task.addOnCompleteListener(Runnable::run) {
            onRead(if (it.isSuccessful) readingOf(it.result, picture) else Reading.Failed(it.exception))
        }
    }

    override fun close() = client.close()
}

internal fun readingOf(labels: List<ImageLabel>): Reading =
    Reading.Labels(labels.map { Label(it.text, it.index, it.confidence.toDouble()) })
