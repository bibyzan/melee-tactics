// SPDX-License-Identifier: GPL-3.0-or-later
// The screen while playing, laid over SDL's game view, which fills the screen:
// the controls, the pick buttons and the fighter grid, placed as the iOS app's
// GameViewController.swift places them.
//
// Landscape: fights are drawn widescreen to the screen's aspect (mode 3,
// melee_host.c); the D-pad and buttons sit over the bottom corners, the picks
// run across the bottom over the fight, and the fighter grid takes the bands
// either side of the 4:3 menus.
// Portrait: Melee's picture at the top (below the HUD's strip in a fight), the
// scene drawn on above and below it, the controls, picks and grid below it.
package com.benrasmussen.meleetactics.ui

import android.annotation.SuppressLint
import android.content.Context
import android.view.View
import android.view.ViewGroup
import com.benrasmussen.meleetactics.MeleeNative

@SuppressLint("ViewConstructor")
class GameScreen(context: Context) : ViewGroup(context) {
    val controls = TouchControls(context)
    val plan = PlanOverlay(context)
    val picker = FighterPicker(context)
    val statusPill = StatusPill(context)
    private var startup: StartupOverlay? = StartupOverlay(context)

    /** Where SDL's game view goes, in this view's coordinates: null for the
     *  whole screen, or in landscape while the fighter grid is up on a narrow
     *  screen, the space between its bands (GameActivity moves the view). */
    var onGameFrame: (android.graphics.Rect?) -> Unit = {}
    private var gameFrame: android.graphics.Rect? = null

    /** A game controller is connected (a handheld's own controls count):
     *  the on-screen D-pad and buttons are not needed. The picks stay, and the
     *  controller moves through them as through the game's own list. */
    var controllerConnected = false
        set(value) {
            if (value == field) return
            field = value
            requestLayout()
        }

    /** The game is drawing its menus: the startup overlay goes. */
    fun startupDone() {
        startup?.finish()
        startup = null
    }

    /** A fight is on: every pick is a tap, so the D-pad and buttons are put
     *  away until the menus come back. */
    var inMatch = false
        set(value) {
            if (value == field) return
            field = value
            plan.overGame = value
            requestLayout()
        }

    private companion object {
        /** Melee's own aspect, which its menus keep (src/pc/widescreen.c). */
        const val MELEE_ASPECT = 73f / 60f
    }

    init {
        addView(controls.dpad)
        addView(controls.face)
        addView(plan.panel)
        addView(picker.left)
        addView(picker.right)
        addView(statusPill)
        startup?.let(::addView)
        // Never stuck behind it: the game reports its menus within seconds.
        postDelayed({ startupDone() }, 90_000)
        plan.onChange = { post { requestLayout() } }
        picker.onVisible = { post { requestLayout() } }
    }

    // Touches the controls do not take go on to the game view below.
    override fun onInterceptTouchEvent(ev: android.view.MotionEvent?) = false

    // The display cutout (a camera hole) to keep clear of: the system bars
    // are hidden while playing (GameActivity), so only it matters.
    private fun safe(): IntArray {
        val cutout = rootWindowInsets?.displayCutout ?: return intArrayOf(0, 0, 0, 0)
        return intArrayOf(cutout.safeInsetLeft, cutout.safeInsetTop, cutout.safeInsetRight, cutout.safeInsetBottom)
    }

    // Only a real change reaches the view: resizing SDL's surface while
    // Vulkan is setting it up fails (VK_ERROR_NATIVE_WINDOW_IN_USE_KHR).
    private fun setGame(frame: android.graphics.Rect?) {
        if (frame == gameFrame) return
        gameFrame = frame
        post { onGameFrame(frame) }
    }

    private fun place(view: View, l: Int, t: Int, w: Int, h: Int) {
        view.measure(MeasureSpec.makeMeasureSpec(maxOf(w, 0), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(maxOf(h, 0), MeasureSpec.EXACTLY))
        view.layout(l, t, l + w, t + h)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        val (sl, st, sr, sb) = safe().toList()
        val landscape = w > h
        plan.landscape = landscape
        picker.landscape = landscape

        if (landscape) {
            MeleeNative.setPictureTop(0f)
            MeleeNative.setHudTop(-1f)
            // The D-pad and buttons over the game's bottom corners.
            val pad = minOf(h * 0.42f, dp(210f)).toInt()
            val bottom = h - maxOf(sb, dp(8f).toInt()) - pad
            place(controls.dpad, maxOf(sl, dp(16f).toInt()), bottom, pad, pad)
            place(controls.face, w - maxOf(sr, dp(16f).toInt()) - pad, bottom, pad, pad)
            // The picks across the bottom, over the fight.
            val bar = plan.barHeight(sb, w - sl - sr)
            place(plan.panel, 0, h - bar, w, bar)
            // The fighter grid in the bands beside the 4:3 menus. On a screen
            // too narrow for both and the menu (16:9), the game view moves in
            // between them while the grid is up, so the menu shows whole.
            val band = maxOf(((w - h * MELEE_ASPECT) / 2).toInt(), dp(170f).toInt())
            place(picker.left, 0, 0, band, h)
            place(picker.right, w - band, 0, band, h)
            setGame(if (picker.isShowing && 2 * band + h * MELEE_ASPECT > w) android.graphics.Rect(band, 0, w - band, h) else null)
        } else {
            setGame(null)
            // The HUD's strip is the bottom quarter of a Melee-shaped picture as
            // wide as the screen (HUD_STRIP_TOP in widescreen.c). Menus have no
            // HUD: their picture starts at the top.
            val picture = w / MELEE_ASPECT
            val hudStrip = if (inMatch) picture * 0.25f else 0f
            val pictureTop = st + hudStrip
            MeleeNative.setPictureTop(if (h > 0) pictureTop / h else 0f)
            MeleeNative.setHudTop(if (inMatch && h > 0) st.toFloat() / h else -1f)
            // Everything else starts below the picture, clear of the game's
            // "Waiting for P1 to pick" line at its foot.
            val top = (pictureTop + picture * 0.95f).toInt()
            val below = h - top
            val pad = minOf(w * 0.44f, (below - sb) * 0.85f, dp(260f)).toInt()
            val area = below - sb
            place(controls.dpad, (w / 2 - pad) / 2, top + (area - pad) / 2, pad, pad)
            place(controls.face, w / 2 + (w / 2 - pad) / 2, top + (area - pad) / 2, pad, pad)
            place(plan.panel, 0, top, w, below)
            place(picker.left, 0, top, w, below)
            place(picker.right, 0, 0, 0, 0)
        }
        // The status pill: near the top, over the screen's title, where it
        // leaves the game's own bottom line (an invite link) readable.
        statusPill.measure(MeasureSpec.makeMeasureSpec(w - dp(32f).toInt(), MeasureSpec.AT_MOST),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
        val pillW = statusPill.measuredWidth
        val pillH = statusPill.measuredHeight
        val pillTop = maxOf(st, dp(10f).toInt()) + dp(4f).toInt()
        statusPill.layout((w - pillW) / 2, pillTop, (w + pillW) / 2, pillTop + pillH)
        startup?.let { place(it, 0, 0, w, h) }
        // Over the game in landscape, the controls are see-through.
        controls.dpad.alpha = if (landscape) 0.7f else 1f
        controls.face.alpha = if (landscape) 0.75f else 1f
        // The picks and the fighter grid are taps: while the grid is up, or the
        // picks in landscape, they replace the controls. During a fight none
        // are shown.
        val hidden = controllerConnected || inMatch || picker.isShowing || (landscape && plan.isShowing)
        controls.dpad.visibility = if (hidden) View.GONE else View.VISIBLE
        controls.face.visibility = if (hidden) View.GONE else View.VISIBLE
    }
}
