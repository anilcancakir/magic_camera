package com.anilcancakir.magic_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.SystemClock
import io.flutter.FlutterInjector
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import org.tensorflow.lite.gpu.GpuDelegate
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors

/** More threads of the processor only take from the camera and the interface. */
private const val MOST_THREADS = 4

/**
 * The app's own `.tflite` detection model, in the only class that names LiteRT. It is loaded only
 * where [DetectorKind.isAvailable].
 *
 * The graphics delegate runs on the thread that made it, so every model has one of its own.
 */
internal class ObjectReader(
    context: Context,
    asset: String,
) : Reader {
    private val thread = Executors.newSingleThreadExecutor { Thread(it, "magic_camera objects") }

    private val model: Fallback<String, Loaded>

    init {
        val path = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val bytes = context.assets.open(path).use { it.readBytes() }
        val file = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes)
        try {
            model =
                thread
                    .submit<Fallback<String, Loaded>> {
                        Fallback(listOf("graphics", "processor"), { Loaded(file, it) }, Loaded::close)
                    }.get()
        } catch (error: ExecutionException) {
            thread.shutdown()
            throw IOException("The model does not load: ${error.cause?.message}")
        }
    }

    override fun read(
        picture: Picture,
        onRead: (Reading) -> Unit,
    ) {
        thread.execute {
            val reading =
                try {
                    val bitmap = (picture as Picture.Photo).bitmap
                    model.run { loaded -> loaded.find(bitmap) }.let { (found, took) ->
                        Reading.Objects(found, took, model.unit)
                    }
                } catch (error: RuntimeException) {
                    Reading.Failed(error)
                }
            onRead(reading)
        }
    }

    /** The model on one unit, tried once: making it throws where it cannot run there. */
    private class Loaded(
        file: ByteBuffer,
        unit: String,
    ) {
        private val delegate = if (unit == "graphics") graphics() else null

        private val interpreter: Interpreter

        private val shape: InputShape
        private val output: Int
        private val columns: Int
        private val input: ByteBuffer
        private val answer: ByteBuffer
        private val pixels: IntArray
        private val canvas: Bitmap

        init {
            val options = Interpreter.Options()
            if (delegate != null) {
                options.addDelegate(delegate)
            } else {
                options.setNumThreads(minOf(MOST_THREADS, Runtime.getRuntime().availableProcessors()))
            }
            file.rewind()
            var made: Interpreter? = null
            try {
                made = Interpreter(file, options)
                shape = InputShape.of(made.getInputTensor(0).shape())
                require(made.getInputTensor(0).dataType() == DataType.FLOAT32) { "The model takes no float32." }
                output =
                    (0 until made.outputTensorCount).firstOrNull { isDetections(made.getOutputTensor(it).shape()) }
                        ?: throw IllegalArgumentException("The model has no output of detections.")
                val tensor = made.getOutputTensor(output)
                require(tensor.dataType() == DataType.FLOAT32) { "The detections are no float32." }
                columns = tensor.shape()[2]
                input = direct(shape.width * shape.height * 3 * 4)
                answer = direct(tensor.numBytes())
                pixels = IntArray(shape.width * shape.height)
                canvas = Bitmap.createBitmap(shape.width, shape.height, Bitmap.Config.ARGB_8888)
                interpreter = made
                run()
            } catch (error: RuntimeException) {
                made?.close()
                delegate?.close()
                throw error
            }
        }

        /** A library that does not load is an `Error`, which must not keep the processor from its turn. */
        private fun graphics(): GpuDelegate =
            try {
                GpuDelegate()
            } catch (error: LinkageError) {
                throw IllegalStateException("The graphics library does not load.", error)
            }

        /** The things in [bitmap], and how long the model ran in ms. */
        fun find(bitmap: Bitmap): Pair<List<Found>, Double> {
            val letterbox = Letterbox(bitmap.width, bitmap.height, shape.width, shape.height)
            fill(bitmap, letterbox)
            val started = SystemClock.elapsedRealtimeNanos()
            run()
            val took = (SystemClock.elapsedRealtimeNanos() - started) / 1e6
            val rows = FloatArray(answer.capacity() / 4)
            answer.rewind()
            answer.asFloatBuffer().get(rows)

            return decodeDetections(rows, columns, letterbox) to took
        }

        private fun run() {
            input.rewind()
            answer.rewind()
            interpreter.runForMultipleInputsOutputs(arrayOf<Any>(input), mapOf<Int, Any>(output to answer))
        }

        private fun fill(
            bitmap: Bitmap,
            letterbox: Letterbox,
        ) {
            Canvas(canvas).apply {
                drawColor(Color.rgb(LETTERBOX_GREY, LETTERBOX_GREY, LETTERBOX_GREY))
                drawBitmap(
                    bitmap,
                    null,
                    RectF(
                        letterbox.left.toFloat(),
                        letterbox.top.toFloat(),
                        (letterbox.left + letterbox.contentWidth).toFloat(),
                        (letterbox.top + letterbox.contentHeight).toFloat(),
                    ),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
            }
            canvas.getPixels(pixels, 0, shape.width, 0, 0, shape.width, shape.height)

            input.rewind()
            val numbers = input.asFloatBuffer()
            val count = pixels.size
            // One bulk copy: a put for every number is slow.
            val row = FloatArray(count * 3)
            for (i in 0 until count) {
                val pixel = pixels[i]
                val red = (pixel shr 16 and 0xFF) / 255f
                val green = (pixel shr 8 and 0xFF) / 255f
                val blue = (pixel and 0xFF) / 255f
                if (shape.isPlanar) {
                    row[i] = red
                    row[count + i] = green
                    row[2 * count + i] = blue
                } else {
                    row[3 * i] = red
                    row[3 * i + 1] = green
                    row[3 * i + 2] = blue
                }
            }
            numbers.put(row)
        }

        fun close() {
            interpreter.close()
            delegate?.close()
        }

        private fun direct(size: Int): ByteBuffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())
    }
}
