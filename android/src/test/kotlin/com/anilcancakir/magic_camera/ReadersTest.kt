package com.anilcancakir.magic_camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class ReadersTest {
    private val readers = Readers()
    private var made = 0

    private val found = Reading.Labels(emptyList())

    private fun spec(
        kind: DetectorKind,
        key: String = "a",
    ) = DetectorSpec(key, kind, everyMs = 0, formats = null, asset = null, maxSide = null, quality = null)

    private fun make(): Reader {
        made++
        return object : Reader {
            override fun read(
                picture: Picture,
                onRead: (Reading) -> Unit,
            ) = Unit
        }
    }

    private fun read(
        kind: DetectorKind,
        reading: Reading = found,
        key: String = "a",
    ) = readers.use(spec(kind, key), ::make, {}) { _, done -> done(reading) }

    @Test
    fun `detectors that look for the same share a reader`() {
        read(DetectorKind.LABELS, key = "a")
        read(DetectorKind.LABELS, key = "b")
        assertEquals(1, made)

        read(DetectorKind.CODES)
        assertEquals(2, made)
    }

    @Test
    fun `a reader that failed is kept`() {
        read(DetectorKind.MODEL, Reading.Failed(null))
        runCatching { readers.use(spec(DetectorKind.MODEL), ::make, {}) { _, _ -> error("broken") } }
        read(DetectorKind.MODEL)

        assertEquals(1, made)
    }

    @Test
    fun `a reader that could not be made is made by the next one`() {
        runCatching { readers.use(spec(DetectorKind.MODEL), { error("no file") }, {}) { _, _ -> } }
        read(DetectorKind.MODEL)

        assertEquals(1, made)
    }

    @Test
    fun `a new reader is not made while another one reads`() {
        read(DetectorKind.LABELS)
        var endOld: (Reading) -> Unit = {}
        readers.use(spec(DetectorKind.LABELS), ::make, {}) { _, done -> endOld = done }

        val isMade = CountDownLatch(1)
        val makeNew = { make().also { isMade.countDown() } }
        thread { readers.use(spec(DetectorKind.MODEL), makeNew, {}) { _, done -> done(found) } }
        assertFalse(isMade.await(100, TimeUnit.MILLISECONDS))
        endOld(found)
        assertTrue(isMade.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `a new reader waits for the ones at work, and they for it`() {
        read(DetectorKind.LABELS)
        var endOld: (Reading) -> Unit = {}
        readers.use(spec(DetectorKind.LABELS), ::make, {}) { _, done -> endOld = done }

        val hasStarted = CountDownLatch(1)
        var endNew: (Reading) -> Unit = {}
        thread {
            readers.use(spec(DetectorKind.MODEL), ::make, {}) { _, done ->
                endNew = done
                hasStarted.countDown()
            }
        }
        assertFalse(hasStarted.await(100, TimeUnit.MILLISECONDS))
        endOld(found)
        assertTrue(hasStarted.await(5, TimeUnit.SECONDS))

        val hasReadAgain = CountDownLatch(1)
        thread { readers.use(spec(DetectorKind.LABELS), ::make, {}) { _, _ -> hasReadAgain.countDown() } }
        assertFalse(hasReadAgain.await(100, TimeUnit.MILLISECONDS))
        endNew(found)
        assertTrue(hasReadAgain.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `a read that throws lets the others go on`() {
        runCatching { readers.use(spec(DetectorKind.CODES), ::make, {}) { _, _ -> error("broken") } }

        val hasRead = CountDownLatch(1)
        thread { readers.use(spec(DetectorKind.LABELS), ::make, { hasRead.countDown() }) { _, done -> done(found) } }
        assertTrue(hasRead.await(5, TimeUnit.SECONDS))
    }
}
