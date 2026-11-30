// SPDX-License-Identifier: GPL-3.0-or-later
// Melee Tactics' link to the other player, driven from the game's own menus
// through melee_host.c, as link.mjs is driven through link_web.c:
//   host(name)  open a lobby others can find; this side is P1
//   join(room)  join one from lobbies
//   refresh()   fetch the open lobbies; lobbies is the latest list or null
//   state       0 none, 1 connecting, 2 open, 3 closed
//   send/receive one whole message each
//   close()     end the session
// It talks to the same lobby server as the browser page and the iOS app, so
// the players can be on any of them. The twin of LinkManager.swift.
package com.benrasmussen.meleetactics.link

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.benrasmussen.meleetactics.Settings
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Request
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONObject
import org.webrtc.PeerConnection
import java.io.IOException
import java.security.SecureRandom

data class Lobby(val room: String, val name: String)

class LinkManager(private val context: Context) {
    @Volatile var session: LinkSession? = null
        private set
    @Volatile var lobbies: List<Lobby>? = null
        private set
    @Volatile private var refreshing = false
    @Volatile private var pendingInvite = ""
    @Volatile private var iceServers = listOf(PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer())
    var log: (String) -> Unit = { android.util.Log.i("MeleeTactics", it) }
    /** Opens the share sheet; set by the game's activity. */
    var share: ((Intent) -> Unit)? = null

    companion object {
        /** The room in meleetactics://join/ROOM or https://server/?join=ROOM. */
        fun room(fromInvite: Uri): String? {
            var room = ""
            if (fromInvite.scheme == "meleetactics") {
                room = if (fromInvite.host == "join") fromInvite.lastPathSegment ?: "" else fromInvite.host ?: ""
            }
            fromInvite.getQueryParameter("join")?.let { room = it }
            room = room.uppercase()
            return room.takeIf { Regex("^[A-Z0-9]{4,12}$").matches(it) }
        }

        private fun roomCode(): String {
            val alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
            val bytes = ByteArray(6).also { SecureRandom().nextBytes(it) }
            return bytes.map { alphabet[(it.toInt() and 0xff) % alphabet.length] }.joinToString("")
        }
    }

    init {
        fetchIceServers()
    }

    /** An invite link opened the app, now or while it runs. */
    fun invite(uri: Uri) {
        room(uri)?.let {
            log("link: invited to lobby $it")
            pendingInvite = it
        }
    }

    val hasPendingInvite get() = pendingInvite.isNotEmpty()

    // The page server lists TURN servers for players behind strict NATs.
    private fun fetchIceServers() {
        LinkSession.http.newCall(Request.Builder().url(Settings.server + "config").build()).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {}
            override fun onResponse(call: Call, response: Response) {
                val list = runCatching { JSONObject(response.body!!.string()).getJSONArray("iceServers") }.getOrNull() ?: return
                val servers = (0 until list.length()).mapNotNull { i ->
                    val entry = list.getJSONObject(i)
                    val urls = entry.optJSONArray("urls")?.let { a -> (0 until a.length()).map(a::getString) }
                        ?: entry.optString("urls").takeIf { it.isNotEmpty() }?.let(::listOf) ?: return@mapNotNull null
                    PeerConnection.IceServer.builder(urls)
                        .setUsername(entry.optString("username", ""))
                        .setPassword(entry.optString("credential", ""))
                        .createIceServer()
                }
                if (servers.isNotEmpty()) iceServers = servers
            }
        })
    }

    // ---- the game's side --------------------------------------------------

    val state get() = session?.state ?: 0
    val isHost get() = session?.isHost ?: false
    val room get() = session?.room ?: ""

    fun host(name: String, open: Boolean): Boolean {
        session?.close()
        session = LinkSession(context, Settings.server, roomCode(), true, name, open, iceServers, Settings.forceRelay, log)
        log("link: hosting ${if (open) "an open" else "a closed"} lobby $room")
        return true
    }

    fun join(room: String): Boolean {
        session?.close()
        session = LinkSession(context, Settings.server, room, false, "", true, iceServers, Settings.forceRelay, log)
        log("link: joining lobby $room")
        return true
    }

    fun close() {
        session?.close()
        session = null
    }

    fun send(bytes: ByteArray) = session?.send(bytes) ?: false
    fun receive() = session?.receive()

    fun refresh() {
        if (refreshing) return
        refreshing = true
        val request = Request.Builder().url(Settings.server + "lobbies").header("Cache-Control", "no-store").build()
        LinkSession.http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                lobbies = emptyList()
                refreshing = false
            }

            override fun onResponse(call: Call, response: Response) {
                val own = session?.room
                lobbies = runCatching {
                    val list = JSONArray(response.body!!.string())
                    (0 until list.length()).map { list.getJSONObject(it) }
                        .map { Lobby(it.getString("room"), it.optString("name")) }
                        .filter { it.room != own }
                }.getOrDefault(emptyList())
                refreshing = false
            }
        })
    }

    // ---- invites ------------------------------------------------------------

    /** The link that joins the hosted room: the lobby server's page, so a
     *  friend without the app can join from a browser. */
    val inviteUrl: String?
        get() = session?.takeIf { it.isHost }?.let { "${Settings.server}?join=${it.room}" }

    /** The share sheet, from the lobby's Share row. */
    fun shareInvite(): Boolean {
        val url = inviteUrl ?: return false
        val open = share ?: return false
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "Play me in Melee Tactics! Tap to join my lobby: $url")
        }
        open(Intent.createChooser(send, "Share invite"))
        return true
    }

    /** The lobby an invite link asked for, once: the game joins it. */
    fun takeInvite(): String {
        val room = pendingInvite
        pendingInvite = ""
        return room
    }
}
