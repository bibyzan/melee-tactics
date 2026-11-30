// SPDX-License-Identifier: GPL-3.0-or-later
// The look the browser page and the iOS app use, so all three read as the same
// game: a near-black field, gold for what is chosen, raised buttons on a dark
// lip. Also Melee's roster and the pick intents' colours. The twin of the iOS
// app's Theme.swift and Roster.swift.
package com.benrasmussen.meleetactics.ui

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.view.HapticFeedbackConstants
import android.view.View

object Theme {
    const val BACKGROUND = 0xff0b0b10.toInt()
    const val TEXT = 0xffe8e8f0.toInt()
    const val DIM = 0xff9a9ab0.toInt()
    const val GOLD = 0xfff0c850.toInt()
    const val GOLD_TOP = 0xffffd866.toInt()
    const val GOLD_BOTTOM = 0xffe0a820.toInt()
    const val GOLD_LIP = 0xff8a6410.toInt()
    const val GOLD_INK = 0xff1a1406.toInt()
    const val ROW_TOP = 0xff34344a.toInt()
    const val ROW_BOTTOM = 0xff26263a.toInt()
    const val ROW_LIP = 0xff14141c.toInt()
    const val BACK = 0xff2c2c3a.toInt()
    const val BACK_LIP = 0xff1a1a22.toInt()
    const val P1 = 0xffd8433f.toInt()
    const val P2 = 0xff3a6ad8.toInt()

    val bold: Typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
    val black: Typeface = Typeface.create("sans-serif-black", Typeface.NORMAL)

    fun withAlpha(colour: Int, alpha: Float) = (colour and 0xffffff) or ((alpha * 255).toInt() shl 24)
}

fun Context.dp(value: Float) = value * resources.displayMetrics.density
fun View.dp(value: Float) = context.dp(value)

// A short tap of the vibration motor for a press (the page's navigator.vibrate).
object Haptics {
    fun press(view: View) = view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
    fun pick(view: View) = view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
}

data class Fighter(val kind: Int, val name: String, val colour: Int)

object Roster {
    // In Melee's own select-screen order, with a short name and a stripe
    // colour. The Ice Climbers are left out: Melee Tactics cannot drive the pair.
    val fighters = listOf(
        22 to "Dr. Mario" to 0xe8e8f0, 8 to "Mario" to 0xe0403a, 7 to "Luigi" to 0x3cb850,
        5 to "Bowser" to 0x6a9a30, 12 to "Peach" to 0xf08cc0, 17 to "Yoshi" to 0x58c858,
        1 to "DK" to 0x9a5a2a, 0 to "Falcon" to 0xc03040, 25 to "Ganon" to 0x5a3a7a,
        20 to "Falco" to 0x4a70d0, 2 to "Fox" to 0xd89a40, 11 to "Ness" to 0xe05050,
        4 to "Kirby" to 0xf4a0c0, 16 to "Samus" to 0xe07020, 18 to "Zelda" to 0xd0a0e0,
        19 to "Sheik" to 0x6070b0, 6 to "Link" to 0x40a040, 21 to "Y. Link" to 0x70c050,
        24 to "Pichu" to 0xf0e070, 13 to "Pikachu" to 0xf0d030, 15 to "Jiggly" to 0xf8b0d0,
        10 to "Mewtwo" to 0xa080c0, 3 to "G&W" to 0x404040, 9 to "Marth" to 0x3a5ac0,
        23 to "Roy" to 0xc04030,
    ).map { (kn, colour) -> Fighter(kn.first, kn.second, 0xff000000.toInt() or colour) }

    val random = Fighter(-1, "Random", 0xffe0b030.toInt())

    fun name(kind: Int) = if (kind < 0) "Random" else fighters.firstOrNull { it.kind == kind }?.name ?: ""
    fun fighter(kind: Int) = if (kind < 0) random else fighters.first { it.kind == kind }

    // A stripe colour for each kind of pick: the part of the label before ':' or '>'.
    private val intentColours = mapOf(
        "Attack" to 0xe0503a, "Smash" to 0xff7a1a, "Dash in" to 0xe0503a, "Anti-air" to 0xf0a030,
        "Grab" to 0xa060e0, "Shield" to 0x40a0f0, "Jump in" to 0x40c070, "Back off" to 0x9a9ab4, "Zone" to 0xf0d040,
        "Air Dodge" to 0x40a0f0, "Jump Away" to 0x9a9ab4, "Drift Away" to 0x9a9ab4, "Fight back" to 0xe0503a,
        "Juggle" to 0x40c070, "Cover" to 0xf0a030, "Wait" to 0x6a6a80,
        "Stand Up" to 0x9a9ab4, "Roll In" to 0x40c070, "Roll Away" to 0x9a9ab4, "Get-up Attack" to 0xe0503a,
        "Stay Down" to 0x6a6a80,
    )

    /** "Attack: Down Tilt" and "Grab > Up Throw" alike: the intent, the move and its colour. */
    fun split(label: String): Triple<String?, String, Int> {
        val intent = label.split(':', '>').first().trim()
        val tint = 0xff000000.toInt() or (intentColours[intent] ?: 0x8a8aa0)
        val match = Regex("^(.+?)(?::\\s*|\\s+>\\s+)(.+)$").find(label)
        return if (match != null) Triple(match.groupValues[1], match.groupValues[2], tint) else Triple(null, label, tint)
    }
}

internal fun mix(a: Int, b: Int, t: Float): Int = Color.argb(
    (Color.alpha(a) + (Color.alpha(b) - Color.alpha(a)) * t).toInt(),
    (Color.red(a) + (Color.red(b) - Color.red(a)) * t).toInt(),
    (Color.green(a) + (Color.green(b) - Color.green(a)) * t).toInt(),
    (Color.blue(a) + (Color.blue(b) - Color.blue(a)) * t).toInt(),
)
