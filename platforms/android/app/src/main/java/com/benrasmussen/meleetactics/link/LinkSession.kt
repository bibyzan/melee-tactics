// SPDX-License-Identifier: GPL-3.0-or-later
// One session with the other player: a WebRTC data channel (reliable,
// ordered) opened through the lobby server's signaling socket,
// /ws?room=CODE&role=host|guest&name=...&open=1|0, exactly as link.mjs and the
// iOS app's LinkSession.swift open one, so a phone can play a browser or
// another phone:
//   server -> {type:'peer'}         the other side is in the room
//   either -> {type:'signal', data} an SDP description or an ICE candidate
//   server -> {type:'peer-left'} / {type:'error', message}
// The host makes the offer once the guest is in. The socket stays open: if no
// direct channel opens within DIRECT_WAIT_MS, or it drops, either side sends
// {type:'use-relay'} and game messages go through the server as
// {type:'relay', data:base64}. Phones on cellular often need that.
//
// The game calls in on its own thread, and WebRTC and the socket call back on
// theirs. The session's own work all runs on one thread of its own, in order
// (as the iOS app's runs on the main queue), and no lock is ever held around a
// WebRTC call: PeerConnection's methods wait for WebRTC's signaling thread,
// which may itself be delivering a callback, so a lock held across one
// deadlocked the game. The game only touches the inbox and the state.
package com.benrasmussen.meleetactics.link

import android.content.Context
import android.util.Base64
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

class LinkSession(
    context: Context,
    server: String,
    val room: String,
    val isHost: Boolean,
    name: String,
    val isOpenLobby: Boolean,
    iceServers: List<PeerConnection.IceServer>,
    private val forceRelay: Boolean,
    private val log: (String) -> Unit,
) {
    companion object {
        const val CONNECTING = 1
        const val OPEN = 2
        const val CLOSED = 3
        private const val DIRECT_WAIT_MS = 8000L

        private var factory: PeerConnectionFactory? = null

        @Synchronized
        private fun factory(context: Context): PeerConnectionFactory = factory ?: run {
            PeerConnectionFactory.initialize(
                PeerConnectionFactory.InitializationOptions.builder(context.applicationContext).createInitializationOptions(),
            )
            PeerConnectionFactory.builder().createPeerConnectionFactory().also { factory = it }
        }

        val http: OkHttpClient by lazy { OkHttpClient() }
    }

    private val worker = Executors.newSingleThreadScheduledExecutor { Thread(it, "link-$room") }
    private fun post(block: () -> Unit) {
        if (!worker.isShutdown) runCatching { worker.execute(block) }
    }
    private val inbox = ConcurrentLinkedQueue<ByteArray>()
    @Volatile var state = CONNECTING
        private set
    @Volatile private var relay = false
    private var peerGone = false
    @Volatile private var channel: DataChannel? = null
    @Volatile private var socketOpen = false
    private var directTimer: ScheduledFuture<*>? = null

    private val peer: PeerConnection?
    private val socket: WebSocket

    init {
        val config = PeerConnection.RTCConfiguration(iceServers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
        }
        peer = factory(context).createPeerConnection(config, PeerObserver())
        if (isHost) {
            peer?.createDataChannel("tactics", DataChannel.Init().apply { ordered = true })?.let(::attach)
        }
        val base = server.replaceFirst(Regex("^http"), "ws")
        fun q(s: String) = URLEncoder.encode(s, "UTF-8")
        val url = "${base}ws?room=${q(room)}&role=${if (isHost) "host" else "guest"}&name=${q(name)}&open=${if (isOpenLobby) 1 else 0}"
        socket = http.newWebSocket(Request.Builder().url(url).build(), SocketListener())
    }

    // ---- the game's side --------------------------------------------------

    fun send(bytes: ByteArray): Boolean {
        if (state != OPEN) return false
        if (relay) return message(JSONObject().put("type", "relay").put("data", Base64.encodeToString(bytes, Base64.NO_WRAP)))
        val c = channel ?: return false
        if (c.state() != DataChannel.State.OPEN) return false
        return c.send(DataChannel.Buffer(ByteBuffer.wrap(bytes), true))
    }

    fun receive(): ByteArray? = inbox.poll()

    fun close() {
        state = CLOSED
        socket.close(1000, null)
        post {
            directTimer?.cancel(false)
            runCatching { channel?.close() }
            runCatching { peer?.close() }
            runCatching { peer?.dispose() }
            worker.shutdown()
        }
    }

    // ---- the signaling socket ---------------------------------------------

    // OkHttp's WebSocket.send is safe from any thread.
    private fun message(message: JSONObject): Boolean = socketOpen && socket.send(message.toString())

    private fun signal(data: JSONObject) {
        message(JSONObject().put("type", "signal").put("data", data))
    }

    private inner class SocketListener : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            socketOpen = true
        }

        override fun onMessage(webSocket: WebSocket, text: String) = post { handle(text) }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            socketOpen = false
            post {
                if (relay) fail("lost the server")
                else if (state == CONNECTING && channel?.state() != DataChannel.State.OPEN) fail(t.message?.let { "cannot reach the server ($it)" } ?: "cannot reach the server")
            }
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            socketOpen = false
            post { if (relay) fail("lost the server") }
        }
    }

    private fun handle(text: String) {
        val message = runCatching { JSONObject(text) }.getOrNull() ?: return
        val data = message.optJSONObject("data")
        when (message.optString("type")) {
            "peer" -> if (forceRelay) {
                useRelay(true, "asked for in Settings")
            } else {
                directTimer?.cancel(false)
                directTimer = worker.schedule({ if (state == CONNECTING) useRelay(true, "no direct connection") },
                    DIRECT_WAIT_MS, TimeUnit.MILLISECONDS)
                if (isHost) makeOffer()
            }
            "relay" -> message.optString("data").takeIf { it.isNotEmpty() }?.let { inbox.add(Base64.decode(it, Base64.DEFAULT)) }
            "use-relay" -> useRelay(false, "the other player asked")
            "signal" -> if (!relay && data != null) {
                data.optJSONObject("description")?.let(::takeDescription)
                data.optJSONObject("candidate")?.let(::takeCandidate)
            }
            "peer-left" -> {
                peerGone = true
                if (relay || state == CONNECTING) fail("the other player left")
            }
            "error" -> fail(message.optString("message", "the server refused"))
        }
    }

    // ---- WebRTC -------------------------------------------------------------

    private open inner class Sdp(val what: String) : SdpObserver {
        override fun onCreateSuccess(sdp: SessionDescription) {}
        override fun onSetSuccess() {}
        override fun onCreateFailure(error: String?) = log("link: $what failed: $error")
        override fun onSetFailure(error: String?) = log("link: $what failed: $error")
    }

    private fun json(sdp: SessionDescription) = JSONObject().put("type", sdp.type.canonicalForm()).put("sdp", sdp.description)

    private fun makeOffer() {
        val pc = peer ?: return
        pc.createOffer(object : Sdp("offer") {
            override fun onCreateSuccess(sdp: SessionDescription) {
                post { pc.setLocalDescription(object : Sdp("offer") {
                    override fun onSetSuccess() = post { signal(JSONObject().put("description", json(sdp))) }
                }, sdp) }
            }
        }, MediaConstraints())
    }

    private fun takeDescription(description: JSONObject) {
        val pc = peer ?: return
        val type = SessionDescription.Type.fromCanonicalForm(description.optString("type"))
        val remote = SessionDescription(type, description.optString("sdp"))
        pc.setRemoteDescription(object : Sdp("description") {
            override fun onSetSuccess() = post {
                if (type != SessionDescription.Type.OFFER) return@post
                pc.createAnswer(object : Sdp("answer") {
                    override fun onCreateSuccess(sdp: SessionDescription) = post {
                        pc.setLocalDescription(object : Sdp("answer") {
                            override fun onSetSuccess() = post { signal(JSONObject().put("description", json(sdp))) }
                        }, sdp)
                    }
                }, MediaConstraints())
            }
        }, remote)
    }

    private fun takeCandidate(candidate: JSONObject) {
        // A browser's last, empty candidate only means "no more".
        val sdp = candidate.optString("candidate").takeIf { it.isNotEmpty() } ?: return
        peer?.addIceCandidate(IceCandidate(candidate.optString("sdpMid", "0"), candidate.optInt("sdpMLineIndex", 0), sdp))
    }

    private fun attach(dc: DataChannel) {
        channel = dc
        dc.registerObserver(object : DataChannel.Observer {
            override fun onBufferedAmountChange(previous: Long) {}
            override fun onStateChange() {
                val now = dc.state()
                post { channelState(now) }
            }
            override fun onMessage(buffer: DataChannel.Buffer) {
                val bytes = ByteArray(buffer.data.remaining())
                buffer.data.get(bytes)
                inbox.add(bytes)
            }
        })
    }

    private fun channelState(now: DataChannel.State) {
        when (now) {
            DataChannel.State.OPEN -> if (!relay) {
                directTimer?.cancel(false)
                state = OPEN
                log("link: open (direct)")
            }
            DataChannel.State.CLOSED -> if (!relay && state != CLOSED) {
                if (peerGone) fail("the other player left") else useRelay(true, "the direct connection dropped")
            }
            else -> {}
        }
    }

    // Both sides end up here, whichever noticed first: game messages then go
    // through the server, which phones on cellular networks often need.
    private fun useRelay(tell: Boolean, why: String) {
        if (relay || state == CLOSED) return
        if (!socketOpen) {
            fail(why)
            return
        }
        relay = true
        directTimer?.cancel(false)
        if (tell) message(JSONObject().put("type", "use-relay"))
        log("link: going through the server ($why)")
        state = OPEN
        runCatching { channel?.close() }
        runCatching { peer?.close() }
    }

    private fun fail(why: String) {
        if (state != CLOSED) log("link: closed ($why)")
        state = CLOSED
        directTimer?.cancel(false)
    }

    private inner class PeerObserver : PeerConnection.Observer {
        override fun onIceCandidate(candidate: IceCandidate) = post {
            signal(JSONObject().put("candidate", JSONObject()
                .put("candidate", candidate.sdp).put("sdpMid", candidate.sdpMid).put("sdpMLineIndex", candidate.sdpMLineIndex)))
        }

        override fun onConnectionChange(newState: PeerConnection.PeerConnectionState) = post {
            if (relay) return@post
            if (newState == PeerConnection.PeerConnectionState.FAILED ||
                (newState == PeerConnection.PeerConnectionState.DISCONNECTED && state == OPEN)
            ) useRelay(true, "direct connection ${newState.name.lowercase()}")
        }

        override fun onDataChannel(dc: DataChannel) = post {
            if (!isHost) {
                attach(dc)
                // It may already be open when it is handed over.
                channelState(dc.state())
            }
        }

        override fun onSignalingChange(s: PeerConnection.SignalingState) {}
        override fun onIceConnectionChange(s: PeerConnection.IceConnectionState) {}
        override fun onIceConnectionReceivingChange(receiving: Boolean) {}
        override fun onIceGatheringChange(s: PeerConnection.IceGatheringState) {}
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) {}
        override fun onAddStream(stream: MediaStream) {}
        override fun onRemoveStream(stream: MediaStream) {}
        override fun onRenegotiationNeeded() {}
        override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {}
    }
}
