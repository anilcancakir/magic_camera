package com.anilcancakir.magic_camera

import android.view.View
import android.view.Window

/**
 * Keeps the screen from dimming and locking between [keepOn] and [letGo], on the window that
 * shows the app at that moment. It asks through a view: Android adds that up with the flag of
 * the window, which is the app's own to set and clear at any time.
 */
internal class ScreenHold {
    private var isWanted = false

    /** The view that was asked from here. */
    private var held: View? = null

    var window: Window? = null
        set(value) {
            clear()
            field = value
            if (isWanted) set()
        }

    fun keepOn() {
        isWanted = true
        set()
    }

    fun letGo() {
        isWanted = false
        clear()
    }

    private fun set() {
        val view = window?.decorView ?: return
        if (view.keepScreenOn) return

        view.keepScreenOn = true
        held = view
    }

    private fun clear() {
        held?.keepScreenOn = false
        held = null
    }
}
