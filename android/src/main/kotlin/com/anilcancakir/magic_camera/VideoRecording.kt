package com.anilcancakir.magic_camera

import android.content.Context
import android.media.MediaMetadataRetriever
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoRecordEvent
import java.io.File
import java.io.IOException
import java.util.concurrent.Executor

/** One recording, from its start to its file. Lives on the main thread. */
internal class VideoRecording(
    private val files: CameraFiles,
    private val work: Executor,
    private val main: Executor,
    private val report: Report,
) {
    interface Report {
        /** It writes. */
        fun started()

        /** The last report. [video] is null when no playable file was left. */
        fun ended(
            video: Map<String, Any?>?,
            isAtLimit: Boolean,
        )
    }

    private val file = files.recording()

    private var recording: Recording? = null

    @Volatile
    private var isDiscarded = false

    /** With [hasAudio] the app needs the microphone permission. */
    @Throws(SecurityException::class)
    fun start(
        context: Context,
        recorder: Recorder,
        hasAudio: Boolean,
        maxDurationMs: Long?,
    ) {
        val output = FileOutputOptions.Builder(file).setDurationLimitMillis(maxDurationMs ?: 0).build()
        val pending = recorder.prepareRecording(context, output)
        if (hasAudio) pending.withAudioEnabled()

        recording =
            pending.start(main) { event ->
                when (event) {
                    is VideoRecordEvent.Start -> report.started()
                    is VideoRecordEvent.Finalize -> finish(event.error)
                }
            }
    }

    /** [Report.ended] follows. */
    fun stop() {
        recording?.stop()
    }

    /** Stops it without a file, and without a further report. */
    fun discard() {
        isDiscarded = true
        stop()
    }

    private fun finish(error: Int) {
        val isAtLimit = error == VideoRecordEvent.Finalize.ERROR_DURATION_LIMIT_REACHED
        work.execute {
            // Several errors leave a file that plays up to them, so the file tells.
            val video = if (isDiscarded) null else describe()
            if (video == null) file.delete()
            main.execute {
                when {
                    !isDiscarded -> report.ended(video, isAtLimit)
                    video != null -> File(video["path"] as String).delete()
                }
            }
        }
    }

    private fun describe(): Map<String, Any?>? {
        if (file.length() == 0L) return null

        val metadata = MediaMetadataRetriever()
        try {
            metadata.setDataSource(file.path)
            val duration = metadata.number(MediaMetadataRetriever.METADATA_KEY_DURATION) ?: return null
            val width = metadata.number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH) ?: return null
            val height = metadata.number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT) ?: return null
            val rotation = metadata.number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) ?: 0
            val isOnItsSide = rotation % 180 != 0

            return mapOf(
                "path" to files.finish(file).path,
                "width" to if (isOnItsSide) height else width,
                "height" to if (isOnItsSide) width else height,
                "duration" to duration,
            )
        } catch (unplayable: RuntimeException) {
            // What the retriever throws for a file that does not play.
            return null
        } catch (unmoved: IOException) {
            return null
        } finally {
            metadata.release()
        }
    }

    private fun MediaMetadataRetriever.number(key: Int): Int? = extractMetadata(key)?.toIntOrNull()
}
