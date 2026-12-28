package com.anilcancakir.magic_camera

import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.PowerManager
import java.util.concurrent.Executor

/** How long the headroom is left alone: asked more often, Android answers nothing. */
private const val HEADROOM_EVERY_MS = 10_000L

/** The model, the system and the battery, for `Camera.host`. */
internal fun describeDevice(context: Context): Map<String, Any?> {
    val battery =
        context
            .getSystemService(BatteryManager::class.java)
            .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)

    return mapOf(
        "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "system" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        "battery" to if (battery in 1..100) battery / 100.0 else null,
    )
}

/**
 * Tells how warm the device is, from Android 10 on, and from Android 11 on its headroom too. Main
 * thread only.
 */
internal class HeatWatch(
    context: Context,
    private val handler: Handler,
    private val report: (Map<String, Any?>) -> Unit,
) {
    private val power = context.getSystemService(PowerManager::class.java)

    private var listener: Any? = null

    private var headroom: Double? = null

    private val poll =
        object : Runnable {
            override fun run() {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return

                val next = power.getThermalHeadroom(0)
                headroom = if (next.isNaN()) null else next.toDouble()
                tell(power.currentThermalStatus)
                handler.postDelayed(this, HEADROOM_EVERY_MS)
            }
        }

    fun start() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || listener != null) return

        // Told the present status at once, and then every change.
        val heard = PowerManager.OnThermalStatusChangedListener(::tell)
        listener = heard
        power.addThermalStatusListener(Executor { handler.post(it) }, heard)
        handler.postDelayed(poll, HEADROOM_EVERY_MS)
    }

    fun stop() {
        handler.removeCallbacks(poll)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            (listener as PowerManager.OnThermalStatusChangedListener?)?.let(power::removeThermalStatusListener)
        }
        listener = null
    }

    private fun tell(status: Int) {
        if (listener != null) report(mapOf("heat" to heatOf(status), "headroom" to headroom))
    }
}
