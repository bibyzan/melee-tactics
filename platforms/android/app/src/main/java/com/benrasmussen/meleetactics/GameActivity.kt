// SPDX-License-Identifier: GPL-3.0-or-later
// The game: SDL's activity, which runs the game (libmelee.so's SDL_main) on
// its own thread, with the app's GameScreen laid over its view. The disc comes
// on the command line, so the game starts as the desktop build does with a
// disc, in Melee Tactics' menus. The twin of the iOS app's GameViewController.
package com.benrasmussen.meleetactics

import android.content.Intent
import android.hardware.input.InputManager
import android.view.InputDevice
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import com.benrasmussen.meleetactics.disc.SelectScreenArt
import com.benrasmussen.meleetactics.disc.StockIcons
import com.benrasmussen.meleetactics.ui.GameScreen
import dev.encounter.aurora.AuroraSurface
import org.libsdl.app.SDLActivity
import org.libsdl.app.SDLSurface
import java.io.File
import kotlin.concurrent.thread

class GameActivity : SDLActivity(), InputManager.InputDeviceListener {
    companion object {
        const val EXTRA_DISC = "disc"
    }

    private val inputs by lazy { getSystemService(INPUT_SERVICE) as InputManager }

    /** A real game controller: a gamepad or joystick that is not virtual. */
    private fun hasController() = InputDevice.getDeviceIds().any { id ->
        InputDevice.getDevice(id)?.let { device ->
            !device.isVirtual && (device.sources and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD ||
                device.sources and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK)
        } == true
    }

    private fun updateController() {
        GameHost.screen?.controllerConnected = hasController()
    }

    override fun onInputDeviceAdded(deviceId: Int) = updateController()
    override fun onInputDeviceRemoved(deviceId: Int) = updateController()
    override fun onInputDeviceChanged(deviceId: Int) = updateController()

    private val disc get() = intent.getStringExtra(EXTRA_DISC) ?: ""

    override fun getLibraries() = arrayOf("melee")
    override fun getMainFunction() = "SDL_main"
    override fun createSDLSurface(context: android.content.Context): SDLSurface = AuroraSurface(context)

    // As the desktop build is started with a disc on its command line.
    override fun getArguments() = arrayOf("--dvd", disc)

    override fun onCreate(savedInstanceState: Bundle?) {
        GameHost.init(this)
        // A launch that never reached the game: this one starts at the default
        // resolution, in case the saved one was the cause.
        if (Settings.bootPending) Settings.forgetRenderScale()
        Settings.bootPending = true
        super.onCreate(savedInstanceState)
        if (mBrokenLibraries) return
        for ((name, value) in Settings.environment) MeleeNative.setEnv(name, value)
        // Debug builds: `--es debugEnv MELEE_A=1,MELEE_B=2` on the launch
        // command adds MELEE_* switches for this run (docs/testing.md).
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            intent.getStringExtra("debugEnv")?.split(' ', ',')?.forEach { pair ->
                val parts = pair.split('=', limit = 2)
                if (parts.size == 2 && parts[0].startsWith("MELEE_")) MeleeNative.setEnv(parts[0], parts[1])
            }
        }
        MeleeNative.install(Settings.renderScale)

        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        immersive()
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        if (pm.isSustainedPerformanceModeSupported) window.setSustainedPerformanceMode(true)
        window.attributes = window.attributes.apply { preferredRefreshRate = 60f }

        val screen = GameScreen(this)
        mLayout?.addView(screen, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        GameHost.screen = screen
        updateController()
        inputs.registerInputDeviceListener(this, null)
        screen.onGameFrame = { frame ->
            mSurface?.layoutParams = if (frame == null) {
                android.widget.RelativeLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            } else {
                android.widget.RelativeLayout.LayoutParams(frame.width(), frame.height()).apply {
                    leftMargin = frame.left
                    topMargin = frame.top
                }
            }
        }
        GameHost.link.share = { startActivity(it) }

        debugPad(intent)

        // Melee's art for the fighter grid, from the disc.
        val file = File(disc)
        thread(name = "disc-art") {
            val icons = StockIcons.load(file)
            val art = SelectScreenArt.load(file)
            runOnUiThread {
                screen.picker.stockIcons = icons ?: emptyMap()
                art?.let { screen.picker.art = it }
            }
        }
    }

    /** Debug builds: `--es debugPad "A,D,A"` on the launch command presses
     *  those pad buttons (A B S=start U D L R) a second and a half apart once
     *  the menus are up, for reaching a screen without touching the device. */
    private fun debugPad(intent: Intent) {
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        // `--es debugOrientation portrait|landscape`: turn there 8 s in, as
        // turning the device would, for testing the rotation path.
        intent.getStringExtra("debugOrientation")?.let { want ->
            android.os.Handler(mainLooper).postDelayed({
                requestedOrientation = if (want == "portrait") android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                else android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            }, 8000)
        }
        val script = intent.getStringExtra("debugPad") ?: return
        val bits = mapOf('A' to MeleeNative.PAD_A, 'B' to MeleeNative.PAD_B, 'S' to MeleeNative.PAD_START,
            'U' to MeleeNative.PAD_UP, 'D' to MeleeNative.PAD_DOWN, 'L' to MeleeNative.PAD_LEFT, 'R' to MeleeNative.PAD_RIGHT)
        val handler = android.os.Handler(mainLooper)
        script.split(',').forEachIndexed { i, key ->
            val bit = key.firstOrNull()?.let(bits::get) ?: return@forEachIndexed
            val at = 6000L + i * 1500L
            handler.postDelayed({ MeleeNative.setPad(bit) }, at)
            handler.postDelayed({ MeleeNative.setPad(0) }, at + 100)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        debugPad(intent)
        intent.data?.let(GameHost.link::invite)
    }

    override fun onDestroy() {
        inputs.unregisterInputDeviceListener(this)
        if (GameHost.screen?.context === this) GameHost.screen = null
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        immersive()
        (mSurface as? dev.encounter.aurora.AuroraSurface)?.syncReady()
    }

    override fun onPause() {
        super.onPause()
        (mSurface as? dev.encounter.aurora.AuroraSurface)?.syncReady()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) immersive()
    }

    /** SDL asks for the orientations of the window the game made, which
     *  aurora limits to landscape (extern/aurora/lib/window.cpp). The app lays
     *  out for every orientation, so it follows the device and Android's
     *  auto-rotate setting instead. */
    override fun setOrientationBis(w: Int, h: Int, resizable: Boolean, hint: String?) {
        requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_FULL_USER
    }

    /** src/pc/android_compat.cpp calls this around the desktop launcher,
     *  which the app never shows (the disc is on the command line). */
    @Suppress("unused", "UNUSED_PARAMETER")
    fun setLauncherActive(active: Boolean) {}

    private fun immersive() {
        if (mBrokenLibraries) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.let {
                it.hide(WindowInsets.Type.systemBars())
                it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
        }
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
    }
}
