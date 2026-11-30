// SPDX-License-Identifier: GPL-3.0-or-later
// On-screen controls: a D-pad for the menus and picks, A, B and Start. They
// drive GameCube controller 1 through the game's virtual pad
// (MeleeNative.setPad). The twin of the iOS app's TouchControls.swift and the
// page's touch.mjs createTouchControls.
package com.benrasmussen.meleetactics.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.view.MotionEvent
import android.view.View
import com.benrasmussen.meleetactics.MeleeNative
import kotlin.math.abs
import kotlin.math.hypot

class TouchControls(context: Context) {
    val dpad = DPadView(context)
    val face = FaceButtonsView(context)
    private var last = -1

    init {
        dpad.onChange = ::update
        face.onChange = ::update
    }

    private fun update() {
        val mask = dpad.direction or face.held
        if (mask == last) return
        if (mask and last.inv() != 0) Haptics.press(dpad)
        last = mask
        MeleeNative.setPad(mask)
    }
}

// A cross on a round base, as on the GameCube pad. It reads the direction
// from where the thumb is, so sliding round it changes direction without
// lifting; the arm under the thumb lights up.
class DPadView(context: Context) : View(context) {
    var direction = 0
        private set
    var onChange: () -> Unit = {}
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> aim(event.x, event.y)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> set(0)
        }
        return true
    }

    private fun aim(px: Float, py: Float) {
        val x = px - width / 2f
        val y = py - height / 2f
        set(
            when {
                hypot(x, y) < width * 0.12f -> 0
                abs(x) > abs(y) -> if (x < 0) MeleeNative.PAD_LEFT else MeleeNative.PAD_RIGHT
                else -> if (y < 0) MeleeNative.PAD_UP else MeleeNative.PAD_DOWN
            },
        )
    }

    private fun set(bit: Int) {
        if (bit == direction) return
        direction = bit
        invalidate()
        onChange()
    }

    override fun onDraw(canvas: Canvas) {
        val s = width.toFloat()
        paint.shader = RadialGradient(s / 2, s * 0.4f, s * 0.7f, 0xff262634.toInt(), 0xff15151c.toInt(), Shader.TileMode.CLAMP)
        canvas.drawCircle(s / 2, s / 2, s / 2, paint)
        paint.shader = null
        paint.color = 0xff3a3a4c.toInt()
        canvas.drawRect(s * 0.33f, s * 0.33f, s * 0.67f, s * 0.67f, paint)
        val arms = listOf(
            MeleeNative.PAD_UP to RectF(s * 0.33f, s * 0.01f, s * 0.67f, s * 0.34f),
            MeleeNative.PAD_DOWN to RectF(s * 0.33f, s * 0.66f, s * 0.67f, s * 0.99f),
            MeleeNative.PAD_LEFT to RectF(s * 0.01f, s * 0.33f, s * 0.34f, s * 0.67f),
            MeleeNative.PAD_RIGHT to RectF(s * 0.66f, s * 0.33f, s * 0.99f, s * 0.67f),
        )
        val glyphs = mapOf(MeleeNative.PAD_UP to "▲", MeleeNative.PAD_DOWN to "▼", MeleeNative.PAD_LEFT to "◀", MeleeNative.PAD_RIGHT to "▶")
        for ((bit, r) in arms) {
            val lit = bit == direction
            paint.shader = LinearGradient(0f, r.top, 0f, r.bottom,
                if (lit) Theme.GOLD_TOP else 0xff44445a.toInt(), if (lit) Theme.GOLD_BOTTOM else 0xff34344a.toInt(),
                Shader.TileMode.CLAMP)
            canvas.drawRoundRect(r, dp(10f), dp(10f), paint)
            paint.shader = null
            paint.color = if (lit) Theme.GOLD_INK else 0xff9a9ab4.toInt()
            paint.textSize = s * 0.09f
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(glyphs.getValue(bit), r.centerX(), r.centerY() + paint.textSize * 0.35f, paint)
        }
    }
}

// A, B and START: domed, with a lip underneath; pressing sinks them onto it.
// Any finger on a button holds it, so A and B can be pressed together.
class FaceButtonsView(context: Context) : View(context) {
    var onChange: () -> Unit = {}
    private data class Button(val bit: Int, val label: String, val colour: Int, val lip: Int, val ink: Int, val pill: Boolean) {
        val rect = RectF()
    }
    private val buttons = listOf(
        Button(MeleeNative.PAD_START, "START", 0xffb9b9c8.toInt(), 0xff6c6c7c.toInt(), 0xff22222c.toInt(), true),
        Button(MeleeNative.PAD_B, "B", 0xffd8433f.toInt(), 0xff862422.toInt(), 0xffffffff.toInt(), false),
        Button(MeleeNative.PAD_A, "A", 0xff2fb86a.toInt(), 0xff1b7040.toInt(), 0xffffffff.toInt(), false),
    )
    private val pointers = HashMap<Int, Int>() // pointer id -> button bit
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val held get() = pointers.values.fold(0) { m, b -> m or b }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val s = (r - l).toFloat()
        buttons[0].rect.set(s * 0.32f, s * 0.06f, s * 0.68f, s * 0.21f)
        buttons[1].rect.set(s * 0.06f, s * 0.68f, s * 0.34f, s * 0.96f)
        buttons[2].rect.set(s * 0.46f, s * 0.40f, s * 0.92f, s * 0.86f)
    }

    private fun hit(x: Float, y: Float) = buttons.firstOrNull { b ->
        val r = RectF(b.rect).apply { inset(-dp(6f), -dp(6f)) }
        r.contains(x, y)
    }?.bit

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val before = held
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                val i = event.actionIndex
                hit(event.getX(i), event.getY(i))?.let { pointers[event.getPointerId(i)] = it }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> pointers.remove(event.getPointerId(event.actionIndex))
            MotionEvent.ACTION_CANCEL -> pointers.clear()
        }
        if (held != before) {
            invalidate()
            onChange()
        }
        return true
    }

    override fun onDraw(canvas: Canvas) {
        val s = width.toFloat()
        for (b in buttons) {
            val down = held and b.bit != 0
            val lip = s * (if (down) 0.004f else 0.025f)
            val sink = if (down) s * 0.022f else 0f
            val r = RectF(b.rect).apply { offset(0f, sink) }
            val radius = r.height() / 2
            paint.shader = null
            paint.color = b.lip
            canvas.drawRoundRect(RectF(r).apply { offset(0f, lip) }, radius, radius, paint)
            paint.color = b.colour
            canvas.drawRoundRect(r, radius, radius, paint)
            // A shine at the top left of the dome.
            paint.shader = RadialGradient(r.left + r.width() * 0.35f, r.top + r.height() * 0.3f, r.width() * 0.45f,
                0x55ffffff, 0x00ffffff, Shader.TileMode.CLAMP)
            canvas.drawRoundRect(r, radius, radius, paint)
            paint.shader = null
            paint.color = b.ink
            paint.typeface = Theme.black
            paint.textAlign = Paint.Align.CENTER
            paint.textSize = s * (if (b.pill) 0.06f else 0.1f)
            paint.letterSpacing = if (b.pill) 0.08f else 0f
            canvas.drawText(b.label, r.centerX(), r.centerY() + paint.textSize * 0.36f, paint)
        }
    }
}
