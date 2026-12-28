package com.anilcancakir.magic_camera

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler

/**
 * What the signals of a frame say beside its picture: where down is, the angle of the lens and how
 * many frames came. Main thread only. The gravity sensor needs no permission and runs only while
 * [use] wants it.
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
    )

    private val manager = context.getSystemService(SensorManager::class.java)

    private val sensor = manager.getDefaultSensor(Sensor.TYPE_GRAVITY)

    private var isOn = false

    private var pull: FloatArray? = null

    fun use(wanted: Boolean) {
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
            "lensAngle" to now.angle?.let { angleAcross(it, now.zoom, now.width, now.height) },
            "frames" to now.frames,
        )
    }

    override fun onSensorChanged(event: SensorEvent) {
        pull = event.values.copyOf(3)
    }

    override fun onAccuracyChanged(
        sensor: Sensor?,
        accuracy: Int,
    ) = Unit
}
