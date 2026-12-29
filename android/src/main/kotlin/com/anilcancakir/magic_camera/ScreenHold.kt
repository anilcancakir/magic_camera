package com.anilcancakir.magic_camera

import android.view.Window
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON

/**
 * Keeps the screen from dimming and locking between [keepOn] and [letGo], on the window that
 * shows the app at that moment. An app that keeps its screen on itself goes on doing so.
 */
internal class ScreenHold {
    private var isWanted = false

    /** The window that has the flag from here. */
    private var held: Window? = null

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
        val window = window ?: return
        if (window.attributes.flags and FLAG_KEEP_SCREEN_ON != 0) return

        window.addFlags(FLAG_KEEP_SCREEN_ON)
        held = window
    }

    private fun clear() {
        held?.clearFlags(FLAG_KEEP_SCREEN_ON)
        held = null
    }
}
