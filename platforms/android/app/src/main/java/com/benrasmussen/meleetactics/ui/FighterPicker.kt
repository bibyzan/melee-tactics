// SPDX-License-Identifier: GPL-3.0-or-later
// The fighter menus (melee_host.c mirrors which one is up), laid out like
// Melee's own character select screen: one grid of every fighter in Melee's
// order with Melee's icons, each player's puck sitting on their choice, and a
// card per player with Melee's portrait. Drag a puck onto a fighter to choose
// it; a tap on a fighter moves the puck touched last. Against the CPU there
// are two pucks with Back and Fight; online, one, with the lobby's other rows
// as buttons. The twin of the iOS app's FighterPicker.swift.
//
// Portrait: all of it below the menu. Landscape: the grid in the left band,
// the cards and buttons in the right.
package com.benrasmussen.meleetactics.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.widget.LinearLayout
import com.benrasmussen.meleetactics.MeleeNative
import com.benrasmussen.meleetactics.disc.SelectScreenArt

class FighterPicker(private val context: Context) {
    val left = panel()
    val right = panel()
    var stockIcons: Map<Int, Bitmap> = emptyMap()
        set(value) { field = value; grid.setArt(art.icons, value); redraw() }
    var art = SelectScreenArt()
        set(value) { field = value; grid.setArt(value.icons, stockIcons); redraw() }
    var landscape = true
        set(value) { if (value != field) { field = value; redraw() } }
    /** A menu is up or not, so the controls can make way. */
    var onVisible: (Boolean) -> Unit = {}

    private data class Menu(val mode: Int, val p1: Int, val p2: Int, val rows: List<String>)
    private var last = Menu(0, -1, -1, emptyList())
    private val grid = SelectGrid(context).apply { onChoose = { slot, kind -> MeleeNative.fighterTap(slot, kind) } }
    private val handler = Handler(Looper.getMainLooper())

    val isShowing get() = last.mode != 0

    private fun panel() = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        visibility = View.GONE
        // Over the menu's backdrop, which fills the screen.
        setBackgroundColor(Theme.withAlpha(Theme.BACKGROUND, 0.55f))
        val pad = context.dp(8f).toInt()
        setPadding(pad, pad, pad, pad)
    }

    fun show(mode: Int, p1: Int, p2: Int, rows: List<String>) {
        last = Menu(mode, p1, p2, rows)
        redraw()
    }

    private fun portrait(kind: Int) = art.portraits[kind] ?: stockIcons[kind]

    private fun redraw() {
        val (mode, p1, p2, rows) = last
        onVisible(mode != 0)
        (grid.parent as? LinearLayout)?.removeView(grid)
        left.removeAllViews()
        right.removeAllViews()
        if (mode == 0) {
            left.visibility = View.GONE
            right.visibility = View.GONE
            return
        }
        if (mode == 3) {
            showLobbies(rows)
            left.visibility = View.VISIBLE
            return
        }
        grid.columns = if (landscape) 4 else 9
        grid.pucks = if (mode == 1) {
            listOf(SelectGrid.Puck(0, "1", Theme.P1, p1), SelectGrid.Puck(1, "2", Theme.P2, p2))
        } else {
            listOf(SelectGrid.Puck(0, "1", Theme.P1, p1))
        }
        val cards: List<View> = if (mode == 1) {
            listOf(PlayerCard(context, "P1", p1, Theme.P1, portrait(p1)), PlayerCard(context, "P2", p2, Theme.P2, portrait(p2)))
        } else {
            listOf(PlayerCard(context, "YOU", p1, Theme.P1, portrait(p1)))
        }
        val buttons: List<View> = if (mode == 1) {
            listOf(action("Back", RaisedButton.Style.BACK, MeleeNative.PAD_B), action("Fight!", RaisedButton.Style.FIGHT, MeleeNative.PAD_START))
        } else {
            rows.mapIndexed { i, label -> rowButton(label, i + 1) } + action("Back", RaisedButton.Style.BACK, MeleeNative.PAD_B)
        }
        val gap = context.dp(10f).toInt()
        val buttonHeight = context.dp(50f).toInt()

        if (landscape) {
            left.addView(grid, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
            val cardHeight = context.dp(if (mode == 1) 120f else 110f).toInt()
            cards.forEachIndexed { i, card ->
                right.addView(card, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, cardHeight).apply {
                    if (i > 0) topMargin = gap
                })
            }
            right.addView(View(context), LinearLayout.LayoutParams(1, 0, 1f))
            buttons.forEach { b ->
                right.addView(b, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, buttonHeight).apply { topMargin = gap })
            }
            right.visibility = View.VISIBLE
        } else {
            // Melee's icons are 64x56: the grid's height follows its width.
            left.addView(grid, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
            val cardRow = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            cards.forEachIndexed { i, card ->
                cardRow.addView(card, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply {
                    if (i > 0) marginStart = context.dp(8f).toInt()
                })
            }
            if (mode == 1) {
                left.addView(cardRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, context.dp(190f).toInt()).apply {
                    topMargin = gap
                })
                // Spare height between the cards and the buttons, which stay under the thumb.
                left.addView(View(context), LinearLayout.LayoutParams(1, 0, 1f))
            } else {
                // Online there are more buttons: the card takes what height is left.
                left.addView(cardRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f).apply {
                    topMargin = gap
                })
            }
            if (mode == 1) {
                val line = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
                buttons.forEachIndexed { i, b ->
                    line.addView(b, LinearLayout.LayoutParams(0, buttonHeight, 1f).apply { if (i > 0) marginStart = gap })
                }
                left.addView(line, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, buttonHeight))
            } else {
                // Two to a line, so the card keeps its height.
                buttons.chunked(if (buttons.size > 3) 2 else 1).forEach { pair ->
                    val line = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
                    pair.forEachIndexed { i, b ->
                        line.addView(b, LinearLayout.LayoutParams(0, buttonHeight, 1f).apply { if (i > 0) marginStart = gap })
                    }
                    left.addView(line, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, buttonHeight).apply { topMargin = gap })
                }
            }
            right.visibility = View.GONE
        }
        left.visibility = View.VISIBLE
    }

    // The open lobbies (mode 3) as buttons: a tap joins (menu row i, chosen
    // with A); with none open, one to create a lobby instead.
    private fun showLobbies(names: List<String>) {
        val gap = context.dp(10f).toInt()
        val height = context.dp(54f).toInt()
        val heading = android.widget.TextView(context).apply {
            text = if (names.isEmpty()) "No open lobbies" else "Open lobbies"
            setTextColor(Theme.GOLD)
            textSize = 17f
            typeface = Theme.bold
        }
        val joins = names.mapIndexed { i, name ->
            RaisedButton(context, RaisedButton.Style.BACK).apply {
                // Same-named lobbies come as "Zelda (VRG5PD)": the code goes last.
                title = Regex("^(.*) \\((\\w+)\\)$").matchEntire(name)
                    ?.let { "Join ${it.groupValues[1]}'s lobby (${it.groupValues[2]})" } ?: "Join $name's lobby"
                textSize = context.dp(16f)
                onTap = { MeleeNative.menuTap(i) }
            }
        }
        val create = RaisedButton(context, RaisedButton.Style.FIGHT).apply {
            title = "Create a lobby"
            textSize = context.dp(16f)
            onTap = { MeleeNative.menuTap(99) } // MELEE_MENU_TAP_CREATE
        }
        val back = action("Back", RaisedButton.Style.BACK, MeleeNative.PAD_B)
        fun add(panel: LinearLayout, view: View) =
            panel.addView(view, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, height).apply { topMargin = gap })
        left.addView(heading)
        if (landscape) {
            joins.forEach { add(left, it) }
            right.addView(View(context), LinearLayout.LayoutParams(1, 0, 1f))
            add(right, create)
            add(right, back)
            right.visibility = View.VISIBLE
        } else {
            (joins + create).forEach { add(left, it) }
            left.addView(View(context), LinearLayout.LayoutParams(1, 0, 1f))
            add(left, back)
            right.visibility = View.GONE
        }
    }

    // A menu row as a button: that row chosen with A.
    private fun rowButton(label: String, row: Int): View {
        val fight = Regex("share|ready|create", RegexOption.IGNORE_CASE).containsMatchIn(label)
        // The game's rows are in capitals; buttons read better in sentence case.
        val text = if (label == label.uppercase()) label.take(1) + label.drop(1).lowercase() else label
        return RaisedButton(context, if (fight) RaisedButton.Style.FIGHT else RaisedButton.Style.BACK).apply {
            title = text
            textSize = context.dp(16f)
            onTap = { MeleeNative.menuTap(row) }
        }
    }

    // A tap on Back or Fight is a press of B or START on the pad.
    private fun action(label: String, style: RaisedButton.Style, bits: Int) = RaisedButton(context, style).apply {
        title = label
        textSize = context.dp(18f)
        onTap = {
            MeleeNative.setPad(bits)
            handler.postDelayed({ MeleeNative.setPad(0) }, 90)
        }
    }
}

// A player's card, as along the bottom of Melee's screen: the player's
// colour, their fighter's portrait and its name.
@SuppressLint("ViewConstructor")
class PlayerCard(context: Context, private val player: String, private val kind: Int, private val colour: Int,
                 private val image: Bitmap?) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()

    override fun onDraw(canvas: Canvas) {
        val radius = dp(10f)
        rect.set(0f, 0f, width.toFloat(), height.toFloat())
        paint.shader = LinearGradient(0f, 0f, width.toFloat(), height.toFloat(),
            Theme.withAlpha(colour, 0.55f), 0xe615151c.toInt(), Shader.TileMode.CLAMP)
        canvas.drawRoundRect(rect, radius, radius, paint)
        paint.shader = null
        // The portrait (136x188) or stock icon at the left, full height.
        val h = height - dp(8f)
        var textLeft = dp(12f)
        if (kind >= 0 && image != null) {
            val w = h * image.width / image.height
            val dst = RectF(dp(6f), dp(4f), dp(6f) + w, dp(4f) + h)
            paint.isFilterBitmap = image.width > 32
            canvas.save()
            canvas.clipRect(rect)
            canvas.drawBitmap(image, null, dst, paint)
            canvas.restore()
            textLeft = dst.right + dp(8f)
        } else if (kind < 0) {
            paint.color = Theme.GOLD
            paint.typeface = Theme.black
            paint.textSize = dp(32f)
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText("?", dp(36f), height / 2f + dp(11f), paint)
            textLeft = dp(72f)
        }
        paint.textAlign = Paint.Align.LEFT
        paint.color = 0xffffffff.toInt()
        paint.typeface = Theme.black
        paint.textSize = dp(13f)
        paint.letterSpacing = 0.08f
        canvas.drawText(player, textLeft, height / 2f - dp(6f), paint)
        paint.letterSpacing = 0f
        paint.typeface = Theme.bold
        paint.textSize = dp(17f)
        val name = Roster.name(kind).uppercase()
        val room = width - textLeft - dp(6f)
        while (paint.measureText(name) > room && paint.textSize > dp(10f)) paint.textSize -= dp(1f)
        canvas.drawText(name, textLeft, height / 2f + dp(16f), paint)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = dp(2f)
        paint.color = colour
        rect.inset(dp(1f), dp(1f))
        canvas.drawRoundRect(rect, radius, radius, paint)
        paint.style = Paint.Style.FILL
    }
}

// The grid of fighters with the players' pucks over it.
class SelectGrid(context: Context) : View(context) {
    data class Puck(val slot: Int, val label: String, val colour: Int, var kind: Int)

    /** A puck was dropped on a fighter: (player slot, character kind, -1 random). */
    var onChoose: (Int, Int) -> Unit = { _, _ -> }
    var columns = 9
        set(value) { if (value != field) { field = value; requestLayout() } }
    var pucks: List<Puck> = emptyList()
        set(value) {
            // A puck under the finger stays there until it is dropped.
            field = value.map { it.copy() }
            invalidate()
        }

    // Melee's select screen, row by row; Sheik takes the Ice Climbers' place
    // beside Zelda (Melee Tactics cannot drive the pair) and Random ends it.
    private val order = listOf(22, 8, 7, 5, 12, 17, 1, 0, 25, 20, 2, 11, 4, 16, 18, 19, 6, 21, 24, 13, 15, 10, 3, 9, 23, -1)
    private var plates: Map<Int, Bitmap> = emptyMap()
    private var stock: Map<Int, Bitmap> = emptyMap()
    private val tiles = ArrayList<RectF>()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var dragging: Int? = null // the puck's index
    private var dragAt = 0f to 0f
    private var dragOffset = 0f to 0f
    private var lastSlot = 0
    private var hovered = -1
    private val gap get() = dp(4f)

    fun setArt(plates: Map<Int, Bitmap>, stock: Map<Int, Bitmap>) {
        this.plates = plates
        this.stock = stock
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) {
            setMeasuredDimension(width, MeasureSpec.getSize(heightMeasureSpec))
            return
        }
        // Tiles shaped like Melee's 64x56 icons.
        val rows = (order.size + columns - 1) / columns
        val tile = (width - gap * (columns - 1)) / columns
        setMeasuredDimension(width, (rows * tile * 56f / 64f + gap * (rows - 1)).toInt())
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        tiles.clear()
        val rows = (order.size + columns - 1) / columns
        val w = (width - gap * (columns - 1)) / columns
        val h = (height - gap * (rows - 1)) / rows
        order.indices.forEach { i ->
            val x = (i % columns) * (w + gap)
            val y = (i / columns) * (h + gap)
            tiles += RectF(x, y, x + w, y + h)
        }
    }

    private val diameter get() = tiles.firstOrNull()?.let { (minOf(it.width(), it.height()) * 0.62f).coerceIn(dp(26f), dp(36f)) } ?: dp(30f)

    // On its fighter's lower corner, P1 left and P2 right, as Melee's coins sit.
    private fun resting(index: Int): Pair<Float, Float> {
        val tile = tiles.getOrNull(order.indexOf(pucks[index].kind)) ?: return 0f to 0f
        val x = if (index == 0) tile.left + diameter * 0.45f else tile.right - diameter * 0.45f
        return x to tile.bottom - diameter * 0.4f
    }

    private fun puckCentre(index: Int) = if (dragging == index) dragAt else resting(index)

    private fun tileAt(x: Float, y: Float) = tiles.indexOfFirst { RectF(it).apply { inset(-gap / 2, -gap / 2) }.contains(x, y) }

    private fun choose(slot: Int, tile: Int) {
        val index = pucks.indexOfFirst { it.slot == slot }
        if (index < 0 || tile < 0) return
        Haptics.pick(this)
        pucks[index].kind = order[tile]
        onChoose(slot, order[tile])
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val x = event.x
        val y = event.y
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                // A puck under the finger (the top one first) is picked up.
                val grab = pucks.indices.reversed().firstOrNull { i ->
                    val (cx, cy) = puckCentre(i)
                    kotlin.math.hypot(cx - x, cy - y) < diameter / 2 + dp(8f)
                }
                if (grab != null) {
                    val (cx, cy) = resting(grab)
                    dragging = grab
                    dragAt = cx to cy
                    dragOffset = (cx - x) to (cy - y)
                    lastSlot = pucks[grab].slot
                    Haptics.press(this)
                } else {
                    hovered = tileAt(x, y)
                }
                parent.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_MOVE -> {
                if (dragging != null) {
                    dragAt = (x + dragOffset.first) to (y + dragOffset.second)
                    hovered = tileAt(dragAt.first, dragAt.second)
                } else {
                    hovered = tileAt(x, y)
                }
            }
            MotionEvent.ACTION_UP -> {
                val index = dragging
                if (index != null) {
                    choose(pucks[index].slot, tileAt(dragAt.first, dragAt.second))
                } else {
                    // A tap moves the puck touched last (P1 to start with).
                    choose(lastSlot, tileAt(x, y))
                }
                dragging = null
                hovered = -1
            }
            MotionEvent.ACTION_CANCEL -> {
                dragging = null
                hovered = -1
            }
        }
        invalidate()
        return true
    }

    override fun onDraw(canvas: Canvas) {
        val radius = dp(5f)
        tiles.forEachIndexed { i, r ->
            val kind = order[i]
            val plate = plates[kind]
            paint.shader = LinearGradient(0f, r.top, 0f, r.bottom, 0xff2c2c3c.toInt(), 0xff16161e.toInt(), Shader.TileMode.CLAMP)
            canvas.drawRoundRect(r, radius, radius, paint)
            paint.shader = null
            canvas.save()
            canvas.clipRect(r)
            if (plate != null) {
                // Melee's own icon, name plate and all.
                paint.isFilterBitmap = true
                canvas.drawBitmap(plate, null, r, paint)
            } else {
                // Sheik (no icon on Melee's screen), Random, or before the art loads.
                val fighter = Roster.fighter(kind)
                paint.color = fighter.colour
                canvas.drawRect(r.left, r.bottom - dp(3f), r.right, r.bottom, paint)
                val icon = stock[kind]
                val nameHeight = r.height() * 0.28f
                if (kind >= 0 && icon != null) {
                    val side = minOf(r.width(), r.height() - nameHeight - dp(3f)) * 0.9f
                    paint.isFilterBitmap = false
                    canvas.drawBitmap(icon, null, Rect(
                        (r.centerX() - side / 2).toInt(), (r.top + dp(2f)).toInt(),
                        (r.centerX() + side / 2).toInt(), (r.top + dp(2f) + side).toInt()), paint)
                }
                paint.textAlign = Paint.Align.CENTER
                paint.typeface = Theme.black
                if (kind < 0) {
                    paint.color = Theme.GOLD
                    paint.textSize = r.height() * 0.5f
                    canvas.drawText("?", r.centerX(), r.centerY() + paint.textSize * 0.35f, paint)
                } else {
                    paint.color = 0xffffffff.toInt()
                    paint.textSize = nameHeight * 0.75f
                    val name = fighter.name.uppercase()
                    while (paint.measureText(name) > r.width() - dp(4f) && paint.textSize > dp(6f)) paint.textSize -= dp(0.5f)
                    canvas.drawText(name, r.centerX(), r.bottom - dp(5f), paint)
                }
            }
            canvas.restore()
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = dp(1.5f)
            paint.color = if (i == hovered) Theme.GOLD else 0xff3a3a4c.toInt()
            canvas.drawRoundRect(r, radius, radius, paint)
            paint.style = Paint.Style.FILL
        }
        // The pucks, the one in hand on top and a little larger.
        val order = pucks.indices.sortedBy { if (it == dragging) 1 else 0 }
        for (i in order) {
            val puck = pucks[i]
            val (cx, cy) = puckCentre(i)
            val d = diameter * (if (i == dragging) 1.25f else 1f)
            paint.color = 0x99000000.toInt()
            canvas.drawCircle(cx, cy + dp(2f), d / 2, paint)
            paint.color = puck.colour
            canvas.drawCircle(cx, cy, d / 2, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = dp(2.5f)
            paint.color = 0xe6ffffff.toInt()
            canvas.drawCircle(cx, cy, d / 2 - dp(1.25f), paint)
            paint.style = Paint.Style.FILL
            paint.color = 0xffffffff.toInt()
            paint.textAlign = Paint.Align.CENTER
            paint.typeface = Theme.black
            paint.textSize = d * 0.5f
            canvas.drawText(puck.label, cx, cy + paint.textSize * 0.36f, paint)
        }
    }
}
