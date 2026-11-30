// SPDX-License-Identifier: GPL-3.0-or-later
// A pick as pictures: each step of the move as a sticker of the fighter doing
// it (rendered by the game on this device, src/melee/tactics/tacticsicons.c)
// on the colour of the GameCube button it is put in with. The twins of the iOS
// app's MoveIcons.swift and touch.mjs moveTile.
package com.benrasmussen.meleetactics.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.LruCache

object MoveIcons {
    /** One step: the button letter, the stick's way (F B U D, - none) and its
     *  sticker, a PNG the bake saved on this device. */
    class Part(val button: Char, val direction: Char, entry: String) {
        /** The sticker's file, with its key frame after a '#': "...05.png#6". */
        private val hash = entry.lastIndexOf('#')
        val key: Int? = if (hash >= 0) entry.substring(hash + 1).toIntOrNull() else null
        val image: Bitmap? = sticker(if (key != null) entry.substring(0, hash) else entry)
        val frameCount: Int get() = image?.let { (it.width / it.height.coerceAtLeast(1)).coerceAtLeast(1) } ?: 0
    }

    /** Where a pick's loop rests: its last step's key frame (the throw, not
     *  the grab), else that step's middle. */
    fun still(parts: List<Part>): Int {
        val last = parts.lastOrNull() ?: return 0
        val before = parts.dropLast(1).sumOf { it.frameCount }
        return before + minOf(last.key ?: (last.frameCount / 2), (last.frameCount - 1).coerceAtLeast(0))
    }

    /** The baked loops (strips of square frames), by file, so redrawn tiles
     *  reuse them. */
    private val stickers = LruCache<String, Bitmap>(64)

    private fun sticker(file: String): Bitmap? {
        if (file.isEmpty()) return null
        stickers.get(file)?.let { return it }
        return BitmapFactory.decodeFile(file)?.also { stickers.put(file, it) }
    }

    /** The game's icon string for a pick (tactics_OptionIcon): parts split by
     *  \u001e, each a button letter, a direction and the sticker's file; "W-"
     *  for waiting. */
    fun parts(icon: String): List<Part> =
        icon.split('\u001e').filter { it.length >= 2 }.map { Part(it[0], it[1], it.substring(2)) }

    /** The input as the game names it: "A→" is side A, "B↑" up B. The
     *  shoulders and sticks go unlettered: the colour says them. */
    fun badge(part: Part): String? {
        val arrow = when (part.direction) { 'F' -> "→"; 'B' -> "←"; 'U' -> "↑"; 'D' -> "↓"; else -> "" }
        val letter = if (part.button in "ABZC") part.button.toString() else ""
        return (letter + arrow).ifEmpty { null }
    }

    /** The name under the pictures: "Forward Air"; "Grab › Up Throw" for the
     *  two-step moves. */
    fun name(label: String, steps: Int): String {
        val (intent, move, _) = Roster.split(label)
        return if (steps > 1 && intent != null && label.contains(">")) "$intent › $move" else move
    }

    /** The name's share of a tile's height. */
    const val NAME_SHARE = 0.2f

    /** GameCube colours: A green, B red, Z purple, the C-stick yellow, the
     *  shoulders grey, X/Y light grey, the control stick dark grey. */
    fun colour(button: Char): Int = when (button) {
        'A' -> 0xff1aa86e.toInt()
        'B' -> 0xffd8413a.toInt()
        'Z' -> 0xff7656d0.toInt()
        'C' -> 0xffe9b417.toInt()
        'R' -> 0xff8c8c9c.toInt()
        'X' -> 0xffc9c9d6.toInt()
        'S' -> 0xff55556a.toInt()
        else -> 0xff3c3c4c.toInt()
    }

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val picture = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val hourglass = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        color = 0xffffffff.toInt()
    }

    /** Seconds per loop frame, in milliseconds. */
    const val FRAME_MS = 45L

    /** A pick's loop: every step's frames in turn (a grab, then its throw),
     *  each a square of its step's strip, the last held a moment. */
    fun frames(parts: List<Part>): List<Pair<Bitmap, Int>> {
        val all = parts.flatMap { part ->
            val image = part.image ?: return@flatMap emptyList()
            val n = (image.width / image.height.coerceAtLeast(1)).coerceAtLeast(1)
            (0 until n).map { image to it }
        }
        return if (all.isEmpty()) all else all + List(2) { all.last() }
    }

    /** Width per height of a tile: a little wider than its square loop. */
    @Suppress("UNUSED_PARAMETER")
    fun aspect(parts: List<Part>): Float = 1.15f

    /** The tile: the loop at [frame] (past the end, its key frame) with the
     *  inputs, the name under it. */
    fun drawTile(canvas: Canvas, parts: List<Part>, frames: List<Pair<Bitmap, Int>>, frame: Int, name: String,
                 face: RectF, radius: Float, ink: Int) {
        val nameHeight = face.height() * NAME_SHARE
        val top = face.top + face.height() * 0.02f
        val size = face.bottom - nameHeight - top
        // On its tile, which wears the button's colour.
        val cell = RectF(face.centerX() - size / 2, top, face.centerX() + size / 2, top + size)
        if (parts.firstOrNull()?.button == 'W') {
            drawHourglass(canvas, cell)
        } else if (frames.isNotEmpty()) {
            val (image, k) = frames[if (frame < frames.size) frame else still(parts).coerceIn(0, frames.size - 1)]
            val side = image.height
            val inset = size * 0.03f
            src.set(k * side, 0, (k + 1) * side, side)
            canvas.drawBitmap(image, src,
                RectF(cell.left + inset, cell.top + inset, cell.right - inset, cell.bottom - inset), picture)
        }
        // The input ("A→", "Z›↑") in a white pill in the tile's top-left corner.
        val inputs = parts.mapNotNull { badge(it) }
        if (inputs.isNotEmpty()) {
            val text = inputs.joinToString("›")
            val h = face.height() * 0.24f
            val inset = face.height() * 0.05f
            badgeText.textSize = h * 0.74f
            badgeText.color = shade(colour(parts.first().button), -0.45f)
            val w = minOf(badgeText.measureText(text) + h * 0.55f, face.width() - 2 * inset)
            val chip = RectF(face.left + inset, face.top + inset, face.left + inset + w, face.top + inset + h)
            canvas.drawRoundRect(chip, h / 2, h / 2, badgeBack)
            canvas.drawText(text, chip.centerX(), chip.bottom - h * 0.27f, badgeText)
        }
        nameText.color = ink
        nameText.textSize = nameHeight * 0.78f
        val room = face.width() - face.height() * 0.12f
        val width = nameText.measureText(name)
        if (width > room) nameText.textSize *= maxOf(room / width, 0.55f)
        canvas.drawText(name, face.centerX(), face.bottom - face.height() * 0.07f, nameText)
    }

    private val src = android.graphics.Rect()
    private val badgeBack = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xffffffff.toInt() }
    private val badgeText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Theme.black
        textAlign = Paint.Align.CENTER
    }

    /** [colour] towards white by [amount] (0..1), or towards black when negative. */
    fun shade(colour: Int, amount: Float): Int {
        val to = if (amount >= 0) 255 else 0
        val t = kotlin.math.abs(amount)
        fun mix(c: Int) = (c + (to - c) * t).toInt().coerceIn(0, 255)
        return (colour and 0xff000000.toInt()) or (mix(colour shr 16 and 0xff) shl 16) or
            (mix(colour shr 8 and 0xff) shl 8) or mix(colour and 0xff)
    }
    private val nameText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Theme.bold
        textAlign = Paint.Align.CENTER
    }

    // Waiting: no move, an hourglass.
    private fun drawHourglass(canvas: Canvas, cell: RectF) {
        val w = cell.width() * 0.22f
        val h = cell.height() * 0.26f
        val cx = cell.centerX()
        val cy = cell.centerY()
        hourglass.color = 0xffffffff.toInt()
        hourglass.strokeWidth = cell.width() * 0.05f
        val glass = Path().apply {
            moveTo(cx - w, cy - h)
            lineTo(cx + w, cy - h)
            lineTo(cx - w, cy + h)
            lineTo(cx + w, cy + h)
            close()
        }
        canvas.drawPath(glass, hourglass)
    }
}
