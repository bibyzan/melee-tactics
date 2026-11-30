// SPDX-License-Identifier: GPL-3.0-or-later
// The raised button the picks and menu actions share: a face on a dark lip
// that a press sinks onto, an optional colour stripe down its left side and a
// small label above its text, and gold once it is chosen. The twin of the iOS
// app's RaisedButton.swift.
package com.benrasmussen.meleetactics.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.view.MotionEvent
import android.view.View

class RaisedButton(context: Context, var style: Style) : View(context) {
    enum class Style { ROW, FIGHT, BACK }

    var title = ""
        set(value) { field = value; invalidate() }
    var small: String? = null
        set(value) { field = value; invalidate() }
    var tint = 0xff8a8aa0.toInt()
        set(value) { field = value; invalidate() }
    var isCurrent = false
        set(value) { field = value; invalidate() }
    var isChosen = false
        set(value) { field = value; invalidate() }
    var textSize = dp(17f)
    /** On touch-down, as the page's pointerdown: a pick counts at once. */
    var onPress: (() -> Unit)? = null
    /** On a finished tap (the share sheet wants one). */
    var onTap: (() -> Unit)? = null

    private var pressed = false
    /** A pick shown as move icons (MoveIcons.kt) instead of its name. */
    var icons: List<MoveIcons.Part>? = null
        set(value) { field = value; loop = value?.let { MoveIcons.frames(it) } ?: emptyList(); invalidate() }
    /** The icons' loop, and the frame of it shown (past the end: its key
     *  frame). TileFlow takes the tiles in turns. */
    var loop: List<Pair<android.graphics.Bitmap, Int>> = emptyList()
        private set
    var loopFrame = Int.MAX_VALUE
        set(value) { if (field != value) { field = value; invalidate() } }
    /** The name under the icons. */
    var iconName = ""
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Theme.bold }
    // Its own paint: the move's StaticLayout keeps using `text` when drawn.
    private val smallText = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Theme.black; letterSpacing = 0.08f }
    private val rect = RectF()
    private val lip get() = if (style == Style.ROW) dp(4f) else dp(3f)

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressed = true
                invalidate()
                onPress?.let { Haptics.pick(this); it() }
            }
            MotionEvent.ACTION_UP -> {
                val inside = event.x in 0f..width.toFloat() && event.y in 0f..height.toFloat()
                pressed = false
                invalidate()
                if (inside) onTap?.let { Haptics.press(this); it() }
            }
            MotionEvent.ACTION_CANCEL -> {
                pressed = false
                invalidate()
            }
        }
        return true
    }

    override fun onDraw(canvas: Canvas) {
        val sunk = pressed || (style == Style.ROW && isChosen)
        val radius = dp(10f)
        val down = if (sunk) lip else 0f
        val gold = style == Style.FIGHT || (style == Style.ROW && isChosen)
        // The lip, then the face sunk onto it while pressed.
        rect.set(0f, lip, width.toFloat(), height.toFloat())
        paint.shader = null
        paint.color = when {
            gold -> Theme.GOLD_LIP
            style == Style.BACK -> Theme.BACK_LIP
            else -> Theme.ROW_LIP
        }
        if (!sunk) canvas.drawRoundRect(rect, radius, radius, paint)
        rect.set(0f, down, width.toFloat(), height - lip + down)
        paint.shader = when {
            gold -> LinearGradient(0f, rect.top, 0f, rect.bottom, Theme.GOLD_TOP, Theme.GOLD_BOTTOM, Shader.TileMode.CLAMP)
            style == Style.BACK -> null
            else -> LinearGradient(0f, rect.top, 0f, rect.bottom, Theme.ROW_TOP, Theme.ROW_BOTTOM, Shader.TileMode.CLAMP)
        }
        paint.color = Theme.BACK
        icons?.let { parts ->
            // The whole tile wears the button's colour; chosen, it stays so
            // and is ringed in gold.
            val colour = MoveIcons.colour(parts.firstOrNull()?.button ?: 'W')
            paint.shader = null
            if (!sunk) {
                rect.set(0f, lip, width.toFloat(), height.toFloat())
                paint.color = MoveIcons.shade(colour, -0.4f)
                canvas.drawRoundRect(rect, radius, radius, paint)
                rect.set(0f, down, width.toFloat(), height - lip + down)
            }
            paint.shader = LinearGradient(0f, rect.top, 0f, rect.bottom, MoveIcons.shade(colour, 0.12f), colour, Shader.TileMode.CLAMP)
            canvas.drawRoundRect(rect, radius, radius, paint)
            paint.shader = null
            val light = parts.firstOrNull()?.button == 'X'
            MoveIcons.drawTile(canvas, parts, loop, loopFrame, iconName, rect, dp(8f),
                if (light) 0xff24242e.toInt() else 0xffffffff.toInt())
            if (isCurrent || isChosen) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = dp(if (isChosen) 3f else 2f)
                paint.color = 0xffe0b030.toInt()
                rect.inset(dp(1f), dp(1f))
                canvas.drawRoundRect(rect, radius, radius, paint)
                rect.inset(-dp(1f), -dp(1f))
                paint.style = Paint.Style.FILL
            }
            return
        }
        canvas.drawRoundRect(rect, radius, radius, paint)
        paint.shader = null
        if (style == Style.ROW) {
            // The intent's colour down the side.
            canvas.save()
            canvas.clipRect(rect.left, rect.top, rect.left + dp(6f), rect.bottom)
            paint.color = tint
            canvas.drawRoundRect(rect, radius, radius, paint)
            canvas.restore()
            if (isCurrent && !isChosen) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = dp(2f)
                paint.color = 0x8ce0b030.toInt()
                rect.inset(dp(1f), dp(1f))
                canvas.drawRoundRect(rect, radius, radius, paint)
                rect.inset(-dp(1f), -dp(1f))
                paint.style = Paint.Style.FILL
            }
        }

        // The text: centred for actions, left-aligned beside the stripe for picks.
        val ink = when {
            gold -> Theme.GOLD_INK
            style == Style.BACK -> 0xffcccccc.toInt()
            else -> Theme.TEXT
        }
        val left = if (style == Style.ROW) dp(16f) else dp(8f)
        val avail = (width - left - dp(8f)).toInt().coerceAtLeast(1)
        text.textSize = textSize
        text.color = ink
        val layout = StaticLayout.Builder.obtain(title, 0, title.length, text, avail)
            .setAlignment(if (style == Style.ROW) Layout.Alignment.ALIGN_NORMAL else Layout.Alignment.ALIGN_CENTER)
            .setMaxLines(2).setEllipsize(TextUtils.TruncateAt.END).build()
        val label = small
        val smallSize = textSize * 0.62f
        val block = layout.height + (if (label != null) smallSize * 1.25f else 0f)
        var y = rect.top + (rect.height() - block) / 2
        if (label != null) {
            smallText.textSize = smallSize
            smallText.color = if (isChosen) 0xff5a4208.toInt() else tint
            canvas.drawText(label.uppercase(), left, y + smallSize, smallText)
            y += smallSize * 1.25f
        }
        canvas.save()
        canvas.translate(left, y)
        layout.draw(canvas)
        canvas.restore()
    }
}

