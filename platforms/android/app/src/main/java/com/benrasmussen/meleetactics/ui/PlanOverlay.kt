// SPDX-License-Identifier: GPL-3.0-or-later
// The pick list as big buttons (melee_host.c mirrors it here) while a break
// waits for this player: below the picture in portrait, in a bar across the
// bottom of the fight in landscape. A tap picks and locks in that move; while
// the other player is choosing, the line above says so instead. The twin of
// the iOS app's PlanOverlay.swift and the page's createPlanOverlay.
package com.benrasmussen.meleetactics.ui

import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import com.benrasmussen.meleetactics.MeleeNative

class PlanOverlay(private val context: Context) {
    val panel = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        visibility = View.GONE
    }
    var landscape = true
        set(value) { if (value != field) { field = value; redraw() } }
    /** Over the fight (in portrait too, where the game view runs under it). */
    var overGame = false
        set(value) { if (value != field) { field = value; redraw() } }
    /** The panel came up, went away or changed size. */
    var onChange: () -> Unit = {}

    private data class Plan(val title: String, val sub: String, val labels: List<String>, val icons: List<String>,
                            val cursor: Int)
    private var last: Plan? = null
    private val rows = ArrayList<RaisedButton>()

    val isShowing get() = last != null
    val count get() = last?.labels?.size ?: 0

    companion object {
        /** Up to this many picks a row in the landscape bar. */
        const val PER_ROW = 5

        // The game's HUD shows the percentages, so the line leaves them out.
        private fun withoutPercent(text: String) = text.replace(Regex("\\s*\\d+%"), "").trim()
    }

    fun show(title: String, sub: String, labels: List<String>, icons: List<String>, cursor: Int) {
        last = Plan(withoutPercent(title), withoutPercent(sub), labels, icons, cursor)
        redraw()
    }

    /** Every pick has its icons: the panel shows tiles rather than names. */
    private val iconMode: Boolean
        get() = last?.let { p -> p.labels.isNotEmpty() && p.icons.size == p.labels.size && p.icons.all { it.isNotEmpty() } } ?: false

    private val flow = TileFlow(context)

    /** Smaller over the fight in landscape; roomier below it in portrait. */
    private fun tileHeight() = context.dp(if (landscape) 78f else 100f)

    fun hide() {
        last = null
        redraw()
    }

    /** The landscape bar's height in pixels: one or two rows of buttons, or
     *  the line alone when there is nothing to pick. */
    fun barHeight(bottomInset: Int, width: Int = 0): Int {
        if (iconMode && width > 0) {
            flow.tileHeight = tileHeight()
            return (context.dp(8f) + flow.heightFor(width - context.dp(16f).toInt()) +
                maxOf(bottomInset.toFloat(), context.dp(8f))).toInt()
        }
        val rowsNeeded = if (count > PER_ROW) 2 else 1
        val head = if (count == 0) context.dp(28f) else 0f
        return (context.dp(8f) + head + rowsNeeded * context.dp(56f) + (rowsNeeded - 1) * context.dp(8f) +
            maxOf(bottomInset.toFloat(), context.dp(8f))).toInt()
    }

    private fun redraw() {
        onChange()
        val plan = last
        panel.removeAllViews()
        rows.clear()
        if (plan == null) {
            panel.visibility = View.GONE
            return
        }
        panel.visibility = View.VISIBLE
        val pad = context.dp(8f).toInt()
        panel.setPadding(pad, pad, pad, pad)
        panel.setBackgroundColor(if (landscape || overGame) Theme.withAlpha(Theme.BACKGROUND, 0.65f) else Theme.BACKGROUND)
        // The buttons speak for themselves; the line is only for when there is
        // nothing to pick ("The other player is choosing...").
        if (plan.labels.isEmpty()) {
            panel.addView(TextView(context).apply {
                text = listOf(plan.title, plan.sub).filter { it.isNotEmpty() }.joinToString("   ")
                setTextColor(Theme.GOLD)
                textSize = 15f
                typeface = Theme.bold
            })
            return
        }
        plan.labels.forEachIndexed { index, label -> rows += row(label, index, plan.cursor) }
        if (iconMode) {
            plan.icons.forEachIndexed { i, icon ->
                rows[i].icons = MoveIcons.parts(icon)
                rows[i].iconName = MoveIcons.name(plan.labels[i], rows[i].icons!!.size)
                rows[i].contentDescription = plan.labels[i]
            }
            (flow.parent as? ViewGroup)?.removeView(flow)
            flow.removeAllViews()
            flow.tileHeight = tileHeight()
            rows.forEach { flow.addView(it) }
            panel.addView(flow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
            return
        }
        val spacing = context.dp(8f).toInt()
        if (landscape) {
            val perRow = if (rows.size > PER_ROW) (rows.size + 1) / 2 else rows.size
            rows.chunked(perRow).forEachIndexed { i, chunk ->
                val line = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
                chunk.forEachIndexed { j, button ->
                    line.addView(button, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply {
                        if (j > 0) marginStart = spacing
                    })
                }
                // A short last row keeps the same widths.
                repeat(perRow - chunk.size) {
                    line.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f).apply { marginStart = spacing })
                }
                panel.addView(line, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f).apply {
                    if (i > 0) topMargin = spacing
                })
            }
        } else {
            rows.forEachIndexed { i, button ->
                panel.addView(button, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f).apply {
                    if (i > 0) topMargin = spacing
                    gravity = Gravity.CENTER_VERTICAL
                })
            }
        }
    }

    private fun row(label: String, index: Int, cursor: Int) = RaisedButton(context, RaisedButton.Style.ROW).apply {
        val (intent, move, colour) = Roster.split(label)
        title = move
        small = intent
        tint = colour
        isCurrent = index == cursor
        textSize = context.dp(if (landscape) 15f else 17f)
        onPress = {
            rows.forEach { it.isCurrent = false }
            isCurrent = true
            isChosen = true
            MeleeNative.planTap(index)
        }
    }
}

/** Tiles in centred rows of one height, as many to a row as fit. */
class TileFlow(context: Context) : ViewGroup(context) {
    var tileHeight = context.dp(76f)
    private val gap = context.dp(8f)

    // The tiles take turns: one plays its loop while the rest rest on their
    // key frames, so the row reads as pictures, not a flicker; a picked tile
    // plays on.
    private var turn = 0
    private var step = 0
    private val tick = object : Runnable {
        override fun run() {
            advance()
            postDelayed(this, MoveIcons.FRAME_MS)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        removeCallbacks(tick)
        postDelayed(tick, MoveIcons.FRAME_MS)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(tick)
        super.onDetachedFromWindow()
    }

    override fun onViewAdded(child: View?) {
        super.onViewAdded(child)
        turn = 0
        step = 0
    }

    private fun advance() {
        val tiles = (0 until childCount).mapNotNull { getChildAt(it) as? RaisedButton }
        if (tiles.isEmpty()) return
        tiles.firstOrNull { it.isChosen }?.let { chosen ->
            tiles.forEach { if (it !== chosen) it.loopFrame = Int.MAX_VALUE }
            chosen.loopFrame = step % (chosen.loop.size + PAUSE).coerceAtLeast(1)
            step++
            return
        }
        turn %= tiles.size
        val tile = tiles[turn]
        tile.loopFrame = step++
        if (step >= tile.loop.size + PAUSE) {
            tile.loopFrame = Int.MAX_VALUE
            step = 0
            turn++
        }
    }

    private companion object {
        /** Rest frames between one tile's turn and the next. */
        const val PAUSE = 1
    }

    private fun widthOf(child: View): Float {
        val parts = (child as? RaisedButton)?.icons ?: emptyList()
        return MoveIcons.aspect(parts) * tileHeight
    }

    private fun rows(width: Int): List<List<Int>> {
        val rows = ArrayList<ArrayList<Int>>().apply { add(ArrayList()) }
        var used = 0f
        for (i in 0 until childCount) {
            val w = widthOf(getChildAt(i))
            if (rows.last().isNotEmpty() && used + gap + w > width) {
                rows.add(ArrayList())
                used = 0f
            }
            used += (if (rows.last().isEmpty()) 0f else gap) + w
            rows.last().add(i)
        }
        return rows
    }

    fun heightFor(width: Int): Float {
        val n = rows(width).size
        return n * tileHeight + (n - 1).coerceAtLeast(0) * gap
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            child.measure(MeasureSpec.makeMeasureSpec(widthOf(child).toInt(), MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(tileHeight.toInt(), MeasureSpec.EXACTLY))
        }
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val width = r - l
        val lines = rows(width)
        var y = ((b - t) - heightFor(width)) / 2
        for (line in lines) {
            val widths = line.map { widthOf(getChildAt(it)) }
            var x = (width - widths.sum() - (line.size - 1).coerceAtLeast(0) * gap) / 2
            line.forEachIndexed { k, i ->
                getChildAt(i).layout(x.toInt(), y.toInt(), (x + widths[k]).toInt(), (y + tileHeight).toInt())
                x += widths[k] + gap
            }
            y += tileHeight + gap
        }
    }
}
