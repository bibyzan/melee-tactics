// SPDX-License-Identifier: GPL-3.0-or-later
// The player's settings, as the iOS app has them in the Settings app: the
// lobby server, going through it always, choosing another disc, and MELEE_*
// test switches. Saved as they change; they take effect at the next launch.
package com.benrasmussen.meleetactics

import android.app.Activity
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import com.benrasmussen.meleetactics.disc.DiscStore
import com.benrasmussen.meleetactics.ui.Theme
import com.benrasmussen.meleetactics.ui.dp

class SettingsActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Settings.init(this)
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val pad = dp(20f).toInt()
            setPadding(pad, pad, pad, pad)
        }
        fun heading(text: String, note: String? = null) {
            column.addView(TextView(this).apply {
                this.text = text
                setTextColor(Theme.GOLD)
                textSize = 15f
                typeface = Theme.bold
                setPadding(0, dp(18f).toInt(), 0, dp(4f).toInt())
            })
            note?.let {
                column.addView(TextView(this).apply {
                    this.text = it
                    setTextColor(Theme.DIM)
                    textSize = 13f
                })
            }
        }
        fun field(value: String, hint: String, type: Int, save: (String) -> Unit) {
            column.addView(EditText(this).apply {
                setText(value)
                this.hint = hint
                inputType = type
                setTextColor(Theme.TEXT)
                setHintTextColor(Theme.DIM)
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                    override fun afterTextChanged(s: Editable?) = save(s.toString())
                })
            })
        }
        fun toggle(label: String, value: Boolean, save: (Boolean) -> Unit) {
            column.addView(Switch(this).apply {
                text = label
                isChecked = value
                setTextColor(Theme.TEXT)
                setPadding(0, dp(8f).toInt(), 0, dp(8f).toInt())
                setOnCheckedChangeListener { _, checked -> save(checked) }
            })
        }

        column.addView(TextView(this).apply {
            text = "Settings"
            setTextColor(Theme.TEXT)
            textSize = 24f
            typeface = Theme.bold
        })
        heading("Online", "The lobby server pairs you with other players, on phones or in a browser. " +
            "Going through the server helps on networks that block direct connections.")
        field(Settings.server, Settings.DEFAULT_SERVER, InputType.TYPE_TEXT_VARIATION_URI) { Settings.server = it }
        toggle("Always go through the server", Settings.forceRelay) { Settings.forceRelay = it }
        heading("Disc")
        column.addView(TextView(this).apply {
            text = "Choose another disc"
            setTextColor(Theme.TEXT)
            textSize = 16f
            setPadding(0, dp(10f).toInt(), 0, dp(10f).toInt())
            setOnClickListener {
                DiscStore.forget(this@SettingsActivity)
                text = "The disc is forgotten. Close and reopen the app to choose another."
                setTextColor(Theme.DIM)
                isEnabled = false
            }
        })
        heading("Testing", "MELEE_* switches from docs/testing.md, as NAME=VALUE separated by spaces. Applied at launch.")
        field(Settings.environmentText, "MELEE_SEED=1", InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS) { Settings.environmentText = it }

        setContentView(ScrollView(this).apply {
            setBackgroundColor(Theme.BACKGROUND)
            addView(column)
        })
    }
}
