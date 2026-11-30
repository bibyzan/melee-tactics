// SPDX-License-Identifier: GPL-3.0-or-later
// The launcher's entry: the only thing to choose before playing is the disc
// (the page's #welcome, the iOS app's WelcomeViewController). A remembered
// disc goes straight into the game. Invite links arrive here too.
package com.benrasmussen.meleetactics

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import com.benrasmussen.meleetactics.disc.DiscStore
import com.benrasmussen.meleetactics.ui.RaisedButton
import com.benrasmussen.meleetactics.ui.Theme
import com.benrasmussen.meleetactics.ui.dp
import java.io.File
import kotlin.concurrent.thread

class WelcomeActivity : Activity() {
    private companion object {
        const val PICK_DISC = 1
    }

    private lateinit var status: TextView
    private lateinit var bar: ProgressBar
    private lateinit var choose: RaisedButton

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        GameHost.init(this)
        intent?.data?.let(GameHost.link::invite)
        DiscStore.remembered(this)?.let {
            play(it)
            return
        }
        build()
    }

    // An invite link while the app runs: the game picks it up from the link.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.data?.let(GameHost.link::invite)
        DiscStore.remembered(this)?.let(::play)
    }

    private fun play(disc: File) {
        startActivity(Intent(this, GameActivity::class.java).putExtra(GameActivity.EXTRA_DISC, disc.path)
            .putExtra("debugPad", intent?.getStringExtra("debugPad"))
            .putExtra("debugOrientation", intent?.getStringExtra("debugOrientation"))
            .putExtra("debugEnv", intent?.getStringExtra("debugEnv"))
            .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
        finish()
    }

    private fun text(value: String, colour: Int, size: Float, bold: Boolean = false) = TextView(this).apply {
        text = value
        setTextColor(colour)
        textSize = size
        gravity = Gravity.CENTER
        if (bold) typeface = Theme.bold
    }

    private fun build() {
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            val pad = dp(24f).toInt()
            setPadding(pad, pad, pad, pad)
        }
        fun add(view: View, top: Float, height: Int = LinearLayout.LayoutParams.WRAP_CONTENT, width: Int = LinearLayout.LayoutParams.MATCH_PARENT) {
            column.addView(view, LinearLayout.LayoutParams(width, height).apply {
                topMargin = dp(top).toInt()
                gravity = Gravity.CENTER_HORIZONTAL
            })
        }
        add(text("MELEE TACTICS", Theme.TEXT, 28f, bold = true).apply { letterSpacing = 0.06f }, 0f)
        if (GameHost.link.hasPendingInvite) {
            add(text("You're invited to a match! Choose your Melee disc and you'll go straight into your friend's lobby.",
                Theme.GOLD, 16f, bold = true), 18f)
        }
        choose = RaisedButton(this, RaisedButton.Style.FIGHT).apply {
            title = "Choose your Melee ISO"
            textSize = dp(18f)
            onTap = ::pick
        }
        add(choose, 26f, dp(56f).toInt(), dp(300f).toInt())
        bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 1000
            visibility = View.GONE
        }
        add(bar, 18f, width = dp(300f).toInt())
        status = text("", 0xffffcc66.toInt(), 14f)
        add(status, 12f)
        add(text("Super Smash Bros. Melee, NTSC 1.02 (GALE01). It stays on this device, and the app remembers it for next time.",
            Theme.DIM, 13f), 18f)
        add(text("Settings", Theme.DIM, 14f, bold = true).apply {
            setPadding(0, dp(12f).toInt(), 0, dp(12f).toInt())
            setOnClickListener { startActivity(Intent(this@WelcomeActivity, SettingsActivity::class.java)) }
        }, 18f, width = LinearLayout.LayoutParams.WRAP_CONTENT)
        setContentView(ScrollView(this).apply {
            setBackgroundColor(Theme.BACKGROUND)
            isFillViewport = true
            addView(column)
        })
    }

    private fun pick() {
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }, PICK_DISC)
    }

    @Deprecated("Activity result API without AndroidX")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri: Uri = data?.data ?: return
        if (requestCode != PICK_DISC || resultCode != RESULT_OK) return
        choose.isEnabled = false
        choose.alpha = 0.5f
        bar.visibility = View.VISIBLE
        bar.progress = 0
        status.text = "Copying the disc…"
        thread(name = "disc-copy") {
            val result = runCatching {
                DiscStore.remember(this, uri) { fraction -> runOnUiThread { bar.progress = (fraction * 1000).toInt() } }
            }
            runOnUiThread {
                bar.visibility = View.GONE
                choose.isEnabled = true
                choose.alpha = 1f
                result.onSuccess {
                    status.text = "Starting…"
                    play(it)
                }.onFailure { status.text = it.message ?: "The disc could not be read." }
            }
        }
    }
}
