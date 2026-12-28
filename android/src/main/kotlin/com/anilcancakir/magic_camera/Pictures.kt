package com.anilcancakir.magic_camera

import android.graphics.Bitmap
import android.graphics.BitmapRegionDecoder
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.os.SystemClock
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.Executor

private const val KEPT_QUALITY = 90

/** A part of a kept picture, with what Dart laid out on it. The numbers are those of [compose]. */
internal class RenderRequest(
    val picture: Long,
    val area: Box,
    val width: Int,
    val height: Int,
    val pad: Int,
    val quality: Int,
    val line: Int,
    val outlines: IntArray,
    val plates: IntArray,
)

/** The kept pictures of the process. They outlive an opening, as the [FrameMemories] do. */
internal object Pictures {
    val raw = RawFrame(SystemClock::elapsedRealtime)

    /** Everything that touches [store] runs here, in the order of the channel. */
    val queue: Executor = singleThread("magic_camera pictures")

    /** Apart from [queue], where a drawing would hold up the raw frame and with it the detector. */
    val drawings: Executor = singleThread("magic_camera drawings")

    val store =
        PictureStore(
            raw,
            queue,
            encode = { raw -> orNull { encode(raw) } },
            cut = { picture, cut -> orNull { cut(picture, cut) } },
        )

    /** Forgets everything that was asked for before. */
    fun clear() {
        raw.clear()
        queue.execute(store::clear)
    }

    /** A JPEG of what [request] asks for of [picture]. On [drawings]. */
    fun render(
        picture: KeptPicture,
        request: RenderRequest,
    ): ByteArray =
        compose(
            picture.pixels(request.area),
            picture.turns,
            picture.isMirrored,
            request.width,
            request.height,
            request.pad,
            request.line,
            request.outlines,
            request.plates,
        ).toJpeg(request.quality)

    private fun encode(raw: Raw): KeptPicture {
        val image = raw.image
        val bytes = ByteArrayOutputStream()
        val isWritten =
            YuvImage(image.bytes, ImageFormat.NV21, image.width, image.height, null)
                .compressToJpeg(Rect(0, 0, image.width, image.height), KEPT_QUALITY, bytes)
        if (!isWritten) throw IOException("The frame cannot be encoded.")

        // The frames of a front camera are not mirrored either: only the preview is.
        return KeptPicture(bytes.toByteArray(), raw.turns, isMirrored = false, raw.area)
    }

    private fun cut(
        picture: KeptPicture,
        cut: Cut,
    ): KeptPicture {
        val part = picture.pixels(cut.area)
        val (width, height) = uprightSize(part.width, part.height, picture.turns, cut.maxSide)
        val upright = compose(part, picture.turns, picture.isMirrored, width, height)

        return KeptPicture(
            upright.toJpeg(KEPT_QUALITY),
            turns = 0,
            isMirrored = false,
            picture.placeOf(cut.area).within(picture.area),
        )
    }

    /** A frame too many is no reason to lose the others, so what fails is only logged. */
    private fun orNull(make: () -> KeptPicture): KeptPicture? =
        try {
            make()
        } catch (error: IOException) {
            Log.w("magic_camera", "A picture could not be kept.", error)
            null
        } catch (error: OutOfMemoryError) {
            Log.w("magic_camera", "A picture could not be kept.", error)
            null
        }
}

/** Only the pixels that show [area] of the whole picture, as they lie in the stored one. */
internal fun KeptPicture.decode(area: Box): Bitmap {
    val decoder = BitmapRegionDecoder.newInstance(jpeg, 0, jpeg.size, false)
    try {
        val rect = bufferRect(placeOf(area), turns, isMirrored, decoder.width, decoder.height)

        return decoder.decodeRegion(
            Rect(rect.left, rect.top, rect.left + rect.width, rect.top + rect.height),
            null,
        ) ?: throw IOException("The kept picture cannot be decoded.")
    } finally {
        decoder.recycle()
    }
}

/** The bitmap goes at once: a part of a 4K picture in both forms is too much to wait for the collector. */
private fun KeptPicture.pixels(area: Box): Pixels {
    val bitmap = decode(area)

    return bitmap.toPixels().also { bitmap.recycle() }
}

internal fun Bitmap.toPixels(): Pixels {
    val colours = IntArray(width * height)
    getPixels(colours, 0, width, 0, 0, width, height)

    return Pixels(width, height, colours)
}

internal fun Pixels.toBitmap(): Bitmap = Bitmap.createBitmap(colours, width, height, Bitmap.Config.ARGB_8888)

private fun Pixels.toJpeg(quality: Int): ByteArray {
    val bytes = ByteArrayOutputStream()
    if (!toBitmap().compress(Bitmap.CompressFormat.JPEG, quality, bytes)) {
        throw IOException("The picture cannot be encoded.")
    }

    return bytes.toByteArray()
}
