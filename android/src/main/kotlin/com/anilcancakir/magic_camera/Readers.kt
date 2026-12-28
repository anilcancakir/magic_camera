package com.anilcancakir.magic_camera

import java.io.IOException
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The readers of the process, made once and never closed.
 *
 * ML Kit's label pipelines share native state. When one of them starts or closes
 * while another one reads, the process now and then dies with a SIGSEGV
 * (https://github.com/googlesamples/mlkit/issues/1083). So sessions and stored
 * pictures use the same readers, and a new one is made and reads for the first
 * time, within which ML Kit loads it, while no other one reads. One that failed
 * stays too: ML Kit tries to load it again with its next read.
 */
internal class Readers {
    private class Kept(
        val reader: Reader,
    ) {
        @Volatile
        var hasRead = false
    }

    /** Fair, so that readers at work do not keep a new one waiting. */
    private val turns = Semaphore(EVERYONE, true)

    private val kept = HashMap<Any, Kept>()

    /**
     * Has the reader of [spec], from [make] when there is none yet, do [read],
     * which calls back once and on any thread. Waits while a new reader starts,
     * so it is not for the main thread. Throws what [make] and [read] throw.
     */
    fun use(
        spec: DetectorSpec,
        make: () -> Reader,
        onRead: (Reading) -> Unit,
        read: (Reader, (Reading) -> Unit) -> Unit,
    ) {
        val key = listOf(spec.kind, spec.formats?.toSet(), spec.asset)
        val turn = if (synchronized(kept) { kept[key] }?.hasRead == true) 1 else EVERYONE

        turns.acquireUninterruptibly(turn)
        // The first of an answer and a throw ends it.
        val hasEnded = AtomicBoolean()
        val end = { if (hasEnded.compareAndSet(false, true)) turns.release(turn) }
        try {
            val mine = synchronized(kept) { kept.getOrPut(key) { Kept(make()) } }
            read(mine.reader) { reading ->
                if (reading !is Reading.Failed) mine.hasRead = true
                end()
                onRead(reading)
            }
        } catch (error: IOException) {
            end()
            throw error
        } catch (error: RuntimeException) {
            end()
            throw error
        }
    }

    companion object {
        /** More than there are ever readers. */
        private const val EVERYONE = 1000

        val shared = Readers()

        /**
         * LiteRT's readers, apart from ML Kit's: a model that loads on the graphics chip takes
         * seconds, which the codes and labels need not wait.
         */
        val objects = Readers()
    }
}
