package com.anilcancakir.magic_camera

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock

/** 100 Hz, which needs no permission. */
private const val TURNING_PERIOD_US = 10_000

/**
 * What the signals and the followed points of a frame say beside its picture: where down is, how the
 * device turned, the angle of the lens and how many frames came. Main thread only. The sensors need
 * no permission and run only while [use] wants them.
 */
internal class Senses(
    context: Context,
    private val handler: Handler,
    private val view: () -> View,
) : SensorEventListener {
    /** What the camera knows now. [angle] is across the long side at zoom 1. */
    class View(
        val quarterTurns: Int,
        val isFront: Boolean,
        val angle: Double?,
        val zoom: Double,
        val width: Int,
        val height: Int,
        val frames: Int,
        /** Whether the phone says that the pictures' clock counts the time asleep, as that of the sensors does. */
        val isOnBootClock: Boolean,
    )

    /** [rows] as the channel carries them, and when the [last] of them was, on the sensor's clock. */
    class Turns(
        val rows: DoubleArray,
        val last: Long?,
    )

    private val manager = context.getSystemService(SensorManager::class.java)

    private val sensor = manager.getDefaultSensor(Sensor.TYPE_GRAVITY)

    private var isOn = false

    private var pull: FloatArray? = null

    private val gyroscope = manager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)

    /** Null while no detector reads it. Each run has its own, so that nothing of the one before is told. */
    private var turnings: TurnSensor? = null

    /** Runs the sensors that a detector reads: for [gravity] as it is now, for [turning] every sample. */
    fun use(
        gravity: Boolean,
        turning: Boolean,
    ) {
        useGravity(gravity)
        if (!turning) {
            turnings?.stop()
            turnings = null
        } else if (turnings == null && gyroscope != null) {
            turnings = TurnSensor(manager, gyroscope)
        }
    }

    private fun useGravity(wanted: Boolean) {
        if (wanted == isOn || sensor == null) return

        isOn = wanted
        if (wanted) {
            manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME, handler)
        } else {
            manager.unregisterListener(this)
            pull = null
        }
    }

    fun read(): Map<String, Any?> {
        val now = view()
        // The sensor tells the push against the fall, Dart wants the pull.
        val gravity =
            pull?.let {
                pictureGravity(-it[0].toDouble(), -it[1].toDouble(), -it[2].toDouble(), now.quarterTurns, now.isFront)
            }

        return mapOf(
            "gravity" to gravity?.toList(),
            "lensAngle" to lensAngle(now),
            "frames" to now.frames,
        )
    }

    /**
     * The turnings that came after [last], which is on the sensor's clock, all without one. They are
     * told on the clock that [taken] is on, when the newest picture was taken.
     */
    fun turns(
        last: Long?,
        taken: Long,
    ): Turns {
        val now = view()
        val samples = turnings?.log?.after(last).orEmpty()
        val asleep = asleepNanos()
        val isOnBootClock = countsSleep(taken, SystemClock.elapsedRealtimeNanos(), asleep, now.isOnBootClock)

        return Turns(
            turnRows(samples, if (isOnBootClock) 0 else asleep, now.quarterTurns, now.isFront),
            samples.lastOrNull()?.at ?: last,
        )
    }

    fun focal(): List<Double>? {
        val now = view()

        return lensAngle(now)?.let { pictureFocal(it, now.width, now.height).toList() }
    }

    private fun lensAngle(now: View): Double? = now.angle?.let { angleAcross(it, now.zoom, now.width, now.height) }

    /**
     * How long the device slept since its boot. The clock is read behind the other, so a thread that is
     * held up between the two makes it longer and never shorter.
     */
    private fun asleepNanos(): Long = (1..3).minOf { -System.nanoTime() + SystemClock.elapsedRealtimeNanos() }

    override fun onSensorChanged(event: SensorEvent) {
        pull = event.values.copyOf(3)
    }

    override fun onAccuracyChanged(
        sensor: Sensor?,
        accuracy: Int,
    ) = Unit
}

/** One run of the gyroscope, on a thread of its own: a busy main thread would lose samples. */
private class TurnSensor(
    private val manager: SensorManager,
    gyroscope: Sensor,
) : SensorEventListener {
    val log = TurnLog()

    private val arrivals = HandlerThread("magic_camera turning").apply { start() }

    init {
        manager.registerListener(this, gyroscope, TURNING_PERIOD_US, Handler(arrivals.looper))
    }

    fun stop() {
        manager.unregisterListener(this)
        arrivals.quitSafely()
    }

    override fun onSensorChanged(event: SensorEvent) =
        log.add(Turning(event.timestamp, event.values[0], event.values[1], event.values[2]))

    override fun onAccuracyChanged(
        sensor: Sensor?,
        accuracy: Int,
    ) = Unit
}
