// SPDX-License-Identifier: GPL-3.0-or-later
// The app's settings: the ones the player changes (SettingsActivity) and the
// ones the game remembers itself. The twin of the iOS app's Settings.swift.
package com.benrasmussen.meleetactics

import android.content.Context
import android.content.SharedPreferences
import java.net.URI

object Settings {
    const val DEFAULT_SERVER = "https://melee-tactics.fly.dev/"
    private lateinit var prefs: SharedPreferences

    fun init(context: Context) {
        if (!::prefs.isInitialized) {
            prefs = context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE)
        }
    }

    /** The lobby server (server/), the same one the browser page is served
     *  from, so phones and browsers find each other. Ends in "/". */
    var server: String
        get() {
            var text = prefs.getString("server", DEFAULT_SERVER)!!.trim()
            if (!text.contains("://")) text = "https://$text"
            if (!text.endsWith("/")) text += "/"
            return runCatching { URI(text).host }.getOrNull()?.let { text } ?: DEFAULT_SERVER
        }
        set(value) = prefs.edit().putString("server", value).apply()

    /** Go through the server (the default): it connects at once, and only the
     *  picks cross it. Off tries a direct WebRTC channel first (the page's ?direct=1). */
    var forceRelay: Boolean
        get() = prefs.getBoolean("force_relay", true)
        set(value) = prefs.edit().putBoolean("force_relay", value).apply()

    /** MELEE_* switches (docs/testing.md), "NAME=VALUE" separated by spaces. */
    var environmentText: String
        get() = prefs.getString("environment", "")!!
        set(value) = prefs.edit().putString("environment", value).apply()

    val environment: List<Pair<String, String>>
        get() = environmentText.split(Regex("[\\s,]+")).mapNotNull { pair ->
            val parts = pair.split("=", limit = 2)
            if (parts.size == 2 && Regex("^MELEE_[A-Z0-9_]+$").matches(parts[0])) parts[0] to parts[1] else null
        }

    // The upscale: the game draws Melee's 640x480 frame at this multiple. The
    // RESOLUTION row in the game's menu sets it; 2x unless changed.
    val renderScale: Float
        get() = prefs.getFloat("render_scale", 2f).takeIf { it in 1f..4f } ?: 2f

    fun setRenderScale(scale: Float) = prefs.edit().putFloat("render_scale", scale).apply()
    fun forgetRenderScale() = prefs.edit().remove("render_scale").apply()

    /** A launch that never reached the game leaves this behind; the next one
     *  then drops a saved resolution, in case that was the cause. */
    var bootPending: Boolean
        get() = prefs.getBoolean("boot_pending", false)
        set(value) = prefs.edit().putBoolean("boot_pending", value).apply()
}
