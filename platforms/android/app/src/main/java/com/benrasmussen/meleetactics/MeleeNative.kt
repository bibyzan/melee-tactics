// SPDX-License-Identifier: GPL-3.0-or-later
// The game (libmelee.so) and the app, through JNI: the external functions
// reach the game (platforms/shell/melee_host.h's MeleeCore* calls), and the
// game calls the @JvmStatic methods (platforms/android/shell/melee_jni.c),
// on SDL's game thread. They hand over to GameHost, which moves UI work to the
// main thread. The twin of the iOS app's GameHost.swift callback table.
package com.benrasmussen.meleetactics

@Suppress("unused") // called from native code
object MeleeNative {
    // GameCube controller bits (melee_host.h MELEE_PAD_*).
    const val PAD_LEFT = 0x0001
    const val PAD_RIGHT = 0x0002
    const val PAD_DOWN = 0x0004
    const val PAD_UP = 0x0008
    const val PAD_A = 0x0100
    const val PAD_B = 0x0200
    const val PAD_START = 0x1000

    // ---- the app to the game ----------------------------------------------

    /** Before SDL starts the game: the callbacks, and the starting resolution. */
    @JvmStatic external fun install(renderScale: Float)
    @JvmStatic external fun setEnv(name: String, value: String)
    @JvmStatic external fun setPad(buttons: Int)
    @JvmStatic external fun planTap(index: Int)
    @JvmStatic external fun fighterTap(slot: Int, kind: Int)
    @JvmStatic external fun menuTap(row: Int)
    @JvmStatic external fun setPictureTop(fraction: Float)
    @JvmStatic external fun setHudTop(fraction: Float)

    // ---- the game to the app (SDL's game thread) ------------------------------

    @JvmStatic fun attach() = GameHost.attach()

    @JvmStatic fun plan(visible: Boolean, title: String, sub: String, labels: Array<String>, icons: Array<String>,
                        cursor: Int): Boolean =
        GameHost.plan(visible, title, sub, labels.toList(), icons.toList(), cursor)

    @JvmStatic fun fighters(mode: Int, p1: Int, p2: Int, rows: Array<String>) =
        GameHost.fighters(mode, p1, p2, rows.toList())

    @JvmStatic fun match(active: Boolean) = GameHost.match(active)

    @JvmStatic fun status(text: String, tone: Int) = GameHost.status(text, tone)

    @JvmStatic fun renderScaleChanged(scale: Float) = Settings.setRenderScale(scale)

    @JvmStatic fun linkHost(name: String, open: Boolean): Boolean = GameHost.link.host(name, open)
    @JvmStatic fun linkJoin(room: String): Boolean = GameHost.link.join(room)
    @JvmStatic fun linkRefresh() = GameHost.link.refresh()

    /** Room and name in turn; null until the first list arrives. */
    @JvmStatic fun linkLobbies(): Array<String>? =
        GameHost.link.lobbies?.flatMap { listOf(it.room, it.name) }?.toTypedArray()

    @JvmStatic fun linkRoom(): String = GameHost.link.room
    @JvmStatic fun linkInviteUrl(): String = GameHost.link.inviteUrl ?: ""
    @JvmStatic fun linkShareInvite(): Boolean = GameHost.link.shareInvite()
    @JvmStatic fun linkTakeInvite(): String = GameHost.link.takeInvite()
    @JvmStatic fun linkState(): Int = GameHost.link.state
    @JvmStatic fun linkIsHost(): Boolean = GameHost.link.isHost
    @JvmStatic fun linkSend(bytes: ByteArray): Boolean = GameHost.link.send(bytes)
    @JvmStatic fun linkRecv(): ByteArray? = GameHost.link.receive()
    @JvmStatic fun linkClose() = GameHost.link.close()
}
