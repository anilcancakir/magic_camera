package com.anilcancakir.magic_camera

import android.content.Context
import android.graphics.Bitmap
import android.media.Image
import java.io.Closeable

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
) {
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
                )
            }
    }
}

/** [library] is a class of the ML Kit library it needs. */
internal enum class DetectorKind(
    private val library: String?,
) {
    CODES("com.google.mlkit.vision.barcode.BarcodeScanning"),
    LABELS("com.google.mlkit.vision.label.defaults.ImageLabelerOptions"),
    MODEL("com.google.mlkit.vision.label.custom.CustomImageLabelerOptions"),
    FRAMES(null),
    ;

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

    data class Failed(
        val cause: Exception?,
    ) : Reading
}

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

internal interface Reader : Closeable {
    /** Calls [onRead] once, on any thread. [picture] stays valid until then. */
    fun read(
        picture: Picture,
        onRead: (Reading) -> Unit,
    )
}

/** The reader of [spec], whose library must be there. */
internal fun readerOf(
    context: Context,
    spec: DetectorSpec,
): Reader =
    when (spec.kind) {
        DetectorKind.CODES -> CodeReader(spec.formats)
        DetectorKind.LABELS -> LabelReader()
        DetectorKind.MODEL -> ModelReader(context, spec.asset!!)
        DetectorKind.FRAMES -> error("Frames are encoded, not read.")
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
        is Reading.Failed -> error("A failure is no result.")
    }

private fun Code.toMap(placed: (Box) -> Box): Map<String, Any?> {
    val box = placed(bounds).clamped()

    return mapOf(
        "value" to value,
        "format" to format,
        "bounds" to mapOf("left" to box.left, "top" to box.top, "width" to box.width, "height" to box.height),
        "corners" to
            corners.flatMap { corner ->
                val spot = placed(Box(corner.x, corner.y, corner.x, corner.y)).clamped()
                listOf(spot.left, spot.top)
            },
    )
}
