// SPDX-License-Identifier: GPL-3.0-or-later
// The app's half of the game's callbacks (MeleeNative): they arrive on SDL's
// game thread and go to the screen on the main thread. The twin of the iOS
// app's GameHost.swift.
package com.benrasmussen.meleetactics

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.benrasmussen.meleetactics.link.LinkManager
import com.benrasmussen.meleetactics.ui.GameScreen

object GameHost {
    private val main = Handler(Looper.getMainLooper())
    lateinit var link: LinkManager
        private set
    @Volatile var screen: GameScreen? = null

    fun init(context: Context) {
        Settings.init(context)
        if (!::link.isInitialized) link = LinkManager(context.applicationContext)
    }

    private fun ui(block: (GameScreen) -> Unit) {
        main.post { screen?.let(block) }
    }

    fun attach() {
        // The screen is laid over SDL's view by GameActivity already.
    }

    /** The game is drawing its menus: this launch worked. */
    private fun reachedGame() {
        if (Settings.bootPending) Settings.bootPending = false
        ui { it.startupDone() }
    }

    fun plan(visible: Boolean, title: String, sub: String, labels: List<String>, icons: List<String>,
             cursor: Int): Boolean {
        reachedGame()
        if (screen == null) return false
        ui { if (visible) it.plan.show(title, sub, labels, icons, cursor) else it.plan.hide() }
        return true
    }

    fun fighters(mode: Int, p1: Int, p2: Int, rows: List<String>) {
        reachedGame()
        ui { it.picker.show(mode, p1, p2, rows) }
    }

    fun match(active: Boolean) = ui { it.inMatch = active }

    fun status(text: String, tone: Int) = ui { it.statusPill.show(text, tone) }
}
