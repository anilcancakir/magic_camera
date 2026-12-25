package com.anilcancakir.magic_camera

import com.google.mlkit.vision.label.ImageLabel
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions

/** ML Kit's bundled labeler, the only class that names it. */
internal class LabelReader :
    MlKitReader<List<ImageLabel>>(
        ImageLabeling.getClient(ImageLabelerOptions.Builder().setConfidenceThreshold(LEAST_CONFIDENCE).build()),
    ) {
    override fun readingOf(
        found: List<ImageLabel>,
        picture: Picture,
    ): Reading = readingOf(found)
}
