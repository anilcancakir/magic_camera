package com.anilcancakir.magic_camera

import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions

/** ML Kit's bundled recogniser of Latin text, the only class that names it. */
internal class TextReader :
    MlKitReader<Text>(
        TextRecognition.getClient(
            TextRecognizerOptions
                .Builder()
                // Its own thread, so that it does not run between the detectors in ML Kit's.
                .setExecutor(singleThread("magic_camera recogniser", Thread.MIN_PRIORITY))
                .build(),
        ),
    ) {
    override fun readingOf(
        found: Text,
        picture: Picture,
    ): Reading =
        Reading.Text(
            found.textBlocks.flatMap { it.lines }.mapNotNull { line ->
                line.boundingBox?.let {
                    TextLine(
                        line.text,
                        Box.ofPixels(it.left, it.top, it.right, it.bottom, picture.width, picture.height).clamped(),
                        line.confidence.toDouble(),
                    )
                }
            },
        )
}
