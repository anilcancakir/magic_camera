package com.anilcancakir.magic_camera

import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode

private val FORMATS =
    mapOf(
        "qr" to Barcode.FORMAT_QR_CODE,
        "ean13" to Barcode.FORMAT_EAN_13,
        "ean8" to Barcode.FORMAT_EAN_8,
        "upcA" to Barcode.FORMAT_UPC_A,
        "upcE" to Barcode.FORMAT_UPC_E,
        "code128" to Barcode.FORMAT_CODE_128,
        "code39" to Barcode.FORMAT_CODE_39,
        "code93" to Barcode.FORMAT_CODE_93,
        "itf" to Barcode.FORMAT_ITF,
        "codabar" to Barcode.FORMAT_CODABAR,
        "dataMatrix" to Barcode.FORMAT_DATA_MATRIX,
        "pdf417" to Barcode.FORMAT_PDF417,
        "aztec" to Barcode.FORMAT_AZTEC,
    )

private val NAMES = FORMATS.entries.associate { (name, format) -> format to name }

/** ML Kit's bundled barcode scanner, the only class that names it. */
internal class CodeReader(
    formats: List<String>?,
) : MlKitReader<List<Barcode>>(BarcodeScanning.getClient(optionsOf(formats))) {
    override fun readingOf(
        found: List<Barcode>,
        picture: Picture,
    ): Reading = Reading.Codes(found.mapNotNull { codeOf(it, picture) })

    /** Null for a code whose content is not text. */
    private fun codeOf(
        barcode: Barcode,
        picture: Picture,
    ): Code? {
        val value = barcode.rawValue ?: return null
        val format = NAMES[barcode.format] ?: return null
        val bounds = barcode.boundingBox ?: return null

        return Code(
            value,
            format,
            Box.ofPixels(bounds.left, bounds.top, bounds.right, bounds.bottom, picture.width, picture.height),
            barcode.cornerPoints.orEmpty().map {
                Spot(it.x.toDouble() / picture.width, it.y.toDouble() / picture.height)
            },
        )
    }

    private companion object {
        fun optionsOf(names: List<String>?): BarcodeScannerOptions {
            // A UPC-A code is an EAN-13 with a leading 0, and may be told as one.
            val wanted = (names ?: FORMATS.keys).flatMap { if (it == "upcA") listOf(it, "ean13") else listOf(it) }
            val formats = wanted.map(FORMATS::getValue).toIntArray()

            return BarcodeScannerOptions
                .Builder()
                .setBarcodeFormats(formats.first(), *formats.copyOfRange(1, formats.size))
                .build()
        }
    }
}
