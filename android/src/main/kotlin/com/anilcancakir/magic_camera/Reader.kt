package com.anilcancakir.magic_camera

import android.content.Context
import android.graphics.Bitmap
import android.media.Image

/** What a detector looks for, as Dart asks for it. */
internal data class DetectorSpec(
    val key: String,
    val kind: DetectorKind,
    val everyMs: Long,
    val formats: List<String>?,
    /** The key of a Flutter asset. */
    val asset: String?,
    val maxSide: Int?,
    val quality: Int?,
    /** The number of the [FrameMemory] that links its frames, for objects that are followed. */
    val follow: Long? = null,
) {
    /** Whether [other] runs what this one does, however often. */
    fun runsLike(other: DetectorSpec): Boolean = copy(everyMs = other.everyMs) == other

    companion object {
        fun listOf(maps: List<Map<String, Any?>>): List<DetectorSpec> =
            maps.map { map ->
                DetectorSpec(
                    key = map["key"] as String,
                    kind = DetectorKind.valueOf((map["kind"] as String).uppercase()),
                    everyMs = (map["every"] as Number).toLong(),
                    formats = (map["formats"] as List<*>?)?.map { it as String },
                    asset = map["asset"] as String?,
                    maxSide = (map["maxSide"] as Number?)?.toInt(),
                    quality = (map["quality"] as Number?)?.toInt(),
                    follow = (map["follow"] as Number?)?.toLong(),
                )
            }
    }
}

/** [library] is a class of the ML Kit or LiteRT library it needs. */
internal enum class DetectorKind(
    private val library: String?,
) {
    CODES("com.google.mlkit.vision.barcode.BarcodeScanning"),
    LABELS("com.google.mlkit.vision.label.defaults.ImageLabelerOptions"),
    MODEL("com.google.mlkit.vision.label.custom.CustomImageLabelerOptions"),
    FRAMES(null),

    // The graphics delegate, which only the switch of this package brings along for certain.
    OBJECTS("org.tensorflow.lite.gpu.GpuDelegate"),
    SIGNALS(null),
    FLOW(null),

    /** No detector of Dart's: [TextReader] reads kept pictures only. */
    TEXT("com.google.mlkit.vision.text.latin.TextRecognizerOptions"),
    ;

    /** Whether it looks at a stored photo too. The others need the frames of a camera. */
    val readsPhotos: Boolean get() = this != FRAMES && this != SIGNALS && this != FLOW

    /** Whether the app was built with the library, which another plugin may also have brought. */
    val isAvailable: Boolean by lazy {
        library == null ||
            try {
                Class.forName(library, false, DetectorKind::class.java.classLoader)
                true
            } catch (absent: ClassNotFoundException) {
                false
            }
    }
}

/** What a reader reads. */
internal sealed interface Picture {
    /** Upright. */
    val width: Int

    /** Upright. */
    val height: Int

    /** A frame of the camera, which [rotationDegrees] makes upright. */
    class Frame(
        val image: Image,
        val rotationDegrees: Int,
    ) : Picture {
        override val width = if (rotationDegrees % 180 == 0) image.width else image.height

        override val height = if (rotationDegrees % 180 == 0) image.height else image.width
    }

    /** An upright [bitmap]. */
    class Photo(
        val bitmap: Bitmap,
    ) : Picture {
        override val width = bitmap.width

        override val height = bitmap.height
    }
}

/** What a reader found. Places are parts of the whole upright picture. */
internal sealed interface Reading {
    data class Codes(
        val codes: List<Code>,
    ) : Reading

    data class Labels(
        val labels: List<Label>,
    ) : Reading

    /** [took] is how long the model ran, in ms, and [unit] what on. */
    data class Objects(
        val found: List<Found>,
        val took: Double,
        val unit: String,
    ) : Reading

    data class Text(
        val lines: List<TextLine>,
    ) : Reading

    data class Failed(
        val cause: Exception?,
    ) : Reading
}

internal data class TextLine(
    val text: String,
    val bounds: Box,
    val confidence: Double,
)

internal data class Code(
    val value: String,
    val format: String,
    val bounds: Box,
    val corners: List<Spot>,
)

internal data class Label(
    val name: String,
    val index: Int,
    val confidence: Double,
)

internal interface Reader {
    /** Calls [onRead] once, on any thread. [picture] stays valid until then. */
    fun read(
        picture: Picture,
        onRead: (Reading) -> Unit,
    )
}

/** A new reader of [spec], whose library must be there. [Readers] keeps it. */
internal fun readerOf(
    context: Context,
    spec: DetectorSpec,
): Reader =
    when (spec.kind) {
        DetectorKind.CODES -> CodeReader(spec.formats)
        DetectorKind.LABELS -> LabelReader()
        DetectorKind.MODEL -> ModelReader(context, spec.asset!!)
        DetectorKind.OBJECTS -> ObjectReader(context, spec.asset!!)
        DetectorKind.FRAMES -> error("Frames are encoded, not read.")
        DetectorKind.SIGNALS -> error("Signals need no reader.")
        DetectorKind.FLOW -> error("Points are followed, not read.")
        DetectorKind.TEXT -> TextReader()
    }

/** The map that Dart reads. [placed] moves a place of the whole frame into the picture. */
internal fun Reading.toMap(
    key: String,
    placed: (Box) -> Box,
): Map<String, Any?> =
    when (this) {
        is Reading.Codes ->
            mapOf(
                "detector" to key,
                "codes" to codes.filter { placed(it.bounds).hasCentreInside }.map { it.toMap(placed) },
            )
        is Reading.Labels ->
            mapOf(
                "detector" to key,
                "labels" to
                    labels.map { mapOf("label" to it.name, "index" to it.index, "confidence" to it.confidence) },
            )
        is Reading.Objects -> objectsMap(key, placed)
        is Reading.Text -> error("Text is no result of a detector.")
        is Reading.Failed -> error("A failure is no result.")
    }

/** What has its centre in the picture, at the place there that [placed] gives. */
internal fun Reading.Objects.inPicture(placed: (Box) -> Box): Reading.Objects =
    copy(found = found.map { it.copy(box = placed(it.box)) }.filter { it.box.hasCentreInside })

/** The boxes travel as one list of numbers: left, top, width and height of each. */
private fun Reading.Objects.objectsMap(
    key: String,
    placed: (Box) -> Box,
): Map<String, Any?> {
    val kept = inPicture(placed).found
    val boxes = FloatArray(kept.size * 4)
    kept.forEachIndexed { i, one ->
        val box = one.box.clamped()
        boxes[i * 4] = box.left.toFloat()
        boxes[i * 4 + 1] = box.top.toFloat()
        boxes[i * 4 + 2] = box.width.toFloat()
        boxes[i * 4 + 3] = box.height.toFloat()
    }

    return mapOf(
        "detector" to key,
        "boxes" to boxes,
        "scores" to FloatArray(kept.size) { kept[it].score },
        "indices" to IntArray(kept.size) { kept[it].index },
        "took" to took,
        "unit" to unit,
    )
}

internal fun Box.toMap(): Map<String, Any?> =
    mapOf(
        "left" to left,
        "top" to top,
        "width" to width,
        "height" to height,
    )

private fun Code.toMap(placed: (Box) -> Box): Map<String, Any?> {
    val box = placed(bounds).clamped()

    return mapOf(
        "value" to value,
        "format" to format,
        "bounds" to box.toMap(),
        "corners" to
            corners.flatMap { corner ->
                val spot = placed(Box(corner.x, corner.y, corner.x, corner.y)).clamped()
                listOf(spot.left, spot.top)
            },
    )
}
