package com.anilcancakir.magic_camera

import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The readers of the process, made once and never closed.
 *
 * ML Kit's label pipelines share native state. When one of them starts or closes
 * while another one reads, the process now and then dies with a SIGSEGV
 * (https://github.com/googlesamples/mlkit/issues/1083). So sessions and stored
 * pictures use the same readers, and one that reads for the first time, which is
 * when ML Kit loads it, does so alone.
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
        val mine = synchronized(kept) { kept.getOrPut(key) { Kept(make()) } }
        val turn = if (mine.hasRead) 1 else EVERYONE

        turns.acquireUninterruptibly(turn)
        // The first of an answer and a throw ends it.
        val hasEnded = AtomicBoolean()
        val end = { if (hasEnded.compareAndSet(false, true)) turns.release(turn) }
        // The next start tries its file again. One that has read stays: then the picture was at fault.
        val forget = {
            if (spec.kind == DetectorKind.MODEL && !mine.hasRead) synchronized(kept) { kept.remove(key, mine) }
        }
        try {
            read(mine.reader) { reading ->
                if (reading is Reading.Failed) forget() else mine.hasRead = true
                end()
                onRead(reading)
            }
        } catch (error: RuntimeException) {
            forget()
            end()
            throw error
        }
    }

    companion object {
        /** More than there are ever readers. */
        private const val EVERYONE = 1000

        val shared = Readers()
    }
}
