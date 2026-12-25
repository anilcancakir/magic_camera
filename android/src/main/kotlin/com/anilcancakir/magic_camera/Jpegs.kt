package com.anilcancakir.magic_camera

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.IOException
import kotlin.math.max
import kotlin.math.min

/** Analysing a larger photo only costs time and memory. */
private const val LONGEST_PHOTO = 4096

/**
 * The [part] of this picture, turned clockwise by [quarterTurns], no side
 * longer than [maxSide]. [part] is of the picture as it lies here.
 */
internal fun Bitmap.cut(
    part: Box,
    quarterTurns: Int,
    maxSide: Int?,
    isMirrored: Boolean,
): Bitmap {
    val pixels = part.toPixels(width, height)
    val scale = min(1f, (maxSide ?: Int.MAX_VALUE).toFloat() / max(pixels.width, pixels.height))
    val change =
        Matrix().apply {
            postScale(scale, scale)
            postRotate(quarterTurns.mod(4) * 90f)
            if (isMirrored) postScale(-1f, 1f)
        }

    return Bitmap.createBitmap(this, pixels.left, pixels.top, pixels.width, pixels.height, change, true)
}

/** [jpeg] with no more pixels than a longest side of [maxSide] of its [part] needs. */
internal fun decode(
    jpeg: ByteArray,
    part: Box,
    maxSide: Int?,
): Bitmap {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, bounds)
    val longest = max(part.width * bounds.outWidth, part.height * bounds.outHeight).toInt()
    val options = BitmapFactory.Options().apply { inSampleSize = sampleSize(longest, maxSide) }

    return BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, options)
        ?: throw IOException("The picture cannot be decoded.")
}

/** A stored photo, upright. */
internal fun decodePhoto(bytes: ByteArray): Bitmap {
    val bitmap = decode(bytes, Box.WHOLE, LONGEST_PHOTO)
    val change = Matrix()
    when (
        ExifInterface(ByteArrayInputStream(bytes))
            .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    ) {
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> change.postScale(-1f, 1f)
        ExifInterface.ORIENTATION_ROTATE_180 -> change.postRotate(180f)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> change.postScale(1f, -1f)
        ExifInterface.ORIENTATION_TRANSPOSE -> {
            change.postRotate(90f)
            change.postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_90 -> change.postRotate(90f)
        ExifInterface.ORIENTATION_TRANSVERSE -> {
            change.postRotate(270f)
            change.postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_270 -> change.postRotate(270f)
        else -> return bitmap
    }

    return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, change, true)
}
