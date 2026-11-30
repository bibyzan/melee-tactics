// SPDX-License-Identifier: GPL-3.0-or-later
// What the game is waiting on, shown plainly: a pill with a spinner, a tick or
// a warning for the menus' status (pc_menu_status), and a full-screen overlay
// while the game starts. The twins of the iOS app's StatusViews.swift.
package com.benrasmussen.meleetactics.ui

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/** PC_STATUS_* in src/pc/plan_ui.h. */
object StatusTone {
    const val NONE = 0
    const val INFO = 1
    const val BUSY = 2
    const val GOOD = 3
    const val ERROR = 4
}

class StatusPill(context: Context) : LinearLayout(context) {
    private val spinner = ProgressBar(context).apply {
        isIndeterminate = true
        indeterminateTintList = android.content.res.ColorStateList.valueOf(Theme.GOLD)
    }
    private val mark = TextView(context).apply {
        typeface = Theme.black
        textSize = 16f
    }
    private val label = TextView(context).apply {
        typeface = Theme.bold
        textSize = 15f
        setTextColor(Theme.TEXT)
        maxLines = 2
    }
    private val shape = GradientDrawable().apply { setColor(Theme.BACKGROUND) }

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        background = shape
        elevation = dp(8f)
        val pad = dp(16f).toInt()
        setPadding(pad, dp(8f).toInt(), pad, dp(8f).toInt())
        val icon = dp(22f).toInt()
        addView(spinner, LayoutParams(icon, icon).apply { marginEnd = dp(8f).toInt() })
        addView(mark, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginEnd = dp(8f).toInt() })
        addView(label)
        alpha = 0f
        visibility = GONE
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        shape.cornerRadius = h / 2f
    }

    fun show(text: String, tone: Int) {
        val visible = tone != StatusTone.NONE && text.isNotEmpty()
        if (visible) {
            label.text = text
            val colour = when (tone) {
                StatusTone.BUSY -> Theme.GOLD
                StatusTone.GOOD -> 0xff40c070.toInt()
                StatusTone.ERROR -> 0xffe0503a.toInt()
                else -> Theme.DIM
            }
            shape.setStroke(dp(1.5f).toInt(), Theme.withAlpha(colour, 0.8f))
            mark.setTextColor(colour)
            mark.text = if (tone == StatusTone.GOOD) "✓" else if (tone == StatusTone.ERROR) "!" else ""
            mark.visibility = if (tone == StatusTone.GOOD || tone == StatusTone.ERROR) VISIBLE else GONE
            spinner.visibility = if (tone == StatusTone.BUSY) VISIBLE else GONE
            if (tone != StatusTone.BUSY) Haptics.press(this)
            visibility = VISIBLE
            animate().alpha(1f).setDuration(200).start()
        } else {
            animate().alpha(0f).setDuration(200).withEndAction { visibility = GONE }.start()
        }
        (parent as? View)?.requestLayout()
    }
}

/** While the game starts: its first frames compile graphics, which on a warm
 *  phone can take a while, so this says so instead of a still screen. */
class StartupOverlay(context: Context) : FrameLayout(context) {
    private val detail = TextView(context).apply {
        textSize = 13f
        setTextColor(Theme.DIM)
        gravity = Gravity.CENTER
    }
    private val started = System.currentTimeMillis()
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            val seconds = (System.currentTimeMillis() - started) / 1000
            if (seconds >= 6) {
                detail.text = "Preparing graphics (${seconds}s). The first start, or a warm phone, can take a little longer."
            }
            handler.postDelayed(this, 1000)
        }
    }

    init {
        setBackgroundColor(Theme.BACKGROUND)
        isClickable = true // nothing behind it answers yet
        val column = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        column.addView(ProgressBar(context).apply {
            isIndeterminate = true
            indeterminateTintList = android.content.res.ColorStateList.valueOf(Theme.GOLD)
        }, LinearLayout.LayoutParams(dp(48f).toInt(), dp(48f).toInt()))
        column.addView(TextView(context).apply {
            text = "Starting Melee Tactics…"
            typeface = Theme.bold
            textSize = 18f
            setTextColor(Theme.TEXT)
            gravity = Gravity.CENTER
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(14f).toInt()
        })
        column.addView(detail, LinearLayout.LayoutParams(dp(300f).toInt(), LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(10f).toInt()
        })
        addView(column, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        handler.post(tick)
    }

    fun finish() {
        handler.removeCallbacks(tick)
        animate().alpha(0f).setDuration(250).withEndAction { (parent as? android.view.ViewGroup)?.removeView(this) }.start()
    }
}
