package com.anilcancakir.magic_camera

import android.content.Context
import com.google.mlkit.common.model.LocalModel
import com.google.mlkit.vision.label.ImageLabel
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.custom.CustomImageLabelerOptions
import io.flutter.FlutterInjector

/** Each label has at least [LEAST_CONFIDENCE], and the confidences of a classifier add up to 1. */
private const val MOST_LABELS = 20

/** The app's own `.tflite` classifier, in the only class that names ML Kit's library for it. */
internal class ModelReader(
    context: Context,
    asset: String,
) : MlKitReader<List<ImageLabel>>(ImageLabeling.getClient(optionsOf(context, asset))) {
    override fun readingOf(
        found: List<ImageLabel>,
        picture: Picture,
    ): Reading = readingOf(found)

    private companion object {
        fun optionsOf(
            context: Context,
            asset: String,
        ): CustomImageLabelerOptions {
            val path = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
            // ML Kit tells a missing file only as a failure of each frame.
            context.assets.open(path).close()

            return CustomImageLabelerOptions
                .Builder(LocalModel.Builder().setAssetFilePath(path).build())
                .setConfidenceThreshold(LEAST_CONFIDENCE)
                .setMaxResultCount(MOST_LABELS)
                .build()
        }
    }
}
