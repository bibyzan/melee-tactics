// SPDX-License-Identifier: GPL-3.0-or-later
// One session with the other player: a WebRTC data channel (reliable,
// ordered) opened through the lobby server's signaling socket,
// /ws?room=CODE&role=host|guest&name=...&open=1|0, exactly as link.mjs opens
// one, so a phone can play a browser or another phone:
//   server -> {type:'peer'}         the other side is in the room
//   either -> {type:'signal', data} an SDP description or an ICE candidate
//   server -> {type:'peer-left'} / {type:'error', message}
// The host makes the offer once the guest is in. The socket stays open: if no
// direct channel opens within directWait, or it drops, either side sends
// {type:'use-relay'} and game messages go through the server as
// {type:'relay', data:base64}. Phones on cellular often need that.
//
// Everything here runs on the main thread, as the game does; WebRTC's and the
// socket's callbacks are moved onto it.
import Foundation
import WebRTC

final class LinkSession: NSObject {
    enum State: Int32 { case connecting = 1, open = 2, closed = 3 }

    let room: String
    let isHost: Bool
    let isOpenLobby: Bool
    private(set) var state: State = .connecting

    private static let directWait: TimeInterval = 8
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    private let log: (String) -> Void
    private let forceRelay: Bool
    private var inbox: [Data] = []
    private var relay = false
    private var peerGone = false
    private var peerConnection: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var socket: URLSessionWebSocketTask?
    private var directTimer: Timer?

    init(server: URL, room: String, host: Bool, name: String, open: Bool, iceServers: [RTCIceServer],
         forceRelay: Bool, log: @escaping (String) -> Void) {
        self.room = room
        self.isHost = host
        self.isOpenLobby = open
        self.forceRelay = forceRelay
        self.log = log
        super.init()

        let config = RTCConfiguration()
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        peerConnection = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self)
        if host, let pc = peerConnection {
            let options = RTCDataChannelConfiguration()
            options.isOrdered = true
            if let dc = pc.dataChannel(forLabel: "tactics", configuration: options) { attach(dc) }
        }

        var url = URLComponents(url: server.appendingPathComponent("ws"), resolvingAgainstBaseURL: false)!
        url.scheme = server.scheme == "https" ? "wss" : "ws"
        url.queryItems = [
            URLQueryItem(name: "room", value: room), URLQueryItem(name: "role", value: host ? "host" : "guest"),
            URLQueryItem(name: "name", value: name), URLQueryItem(name: "open", value: open ? "1" : "0"),
        ]
        let task = URLSession.shared.webSocketTask(with: url.url!)
        socket = task
        task.resume()
        listen()
    }

    // ---- the game's side --------------------------------------------------

    func send(_ bytes: Data) -> Bool {
        guard state == .open else { return false }
        if relay { return post(["type": "relay", "data": bytes.base64EncodedString()]) }
        guard let channel, channel.readyState == .open else { return false }
        return channel.sendData(RTCDataBuffer(data: bytes, isBinary: true))
    }

    func receive() -> Data? { inbox.isEmpty ? nil : inbox.removeFirst() }

    func close() {
        directTimer?.invalidate()
        channel?.close()
        peerConnection?.close()
        socket?.cancel(with: .normalClosure, reason: nil)
        state = .closed
    }

    // ---- the signaling socket ---------------------------------------------

    @discardableResult
    private func post(_ message: [String: Any]) -> Bool {
        guard let socket, socket.state == .running,
              let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else { return false }
        socket.send(.string(text)) { _ in }
        return true
    }

    private func signal(_ data: [String: Any]) { post(["type": "signal", "data": data]) }

    private func listen() {
        socket?.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(.string(let text)):
                    self.handle(text)
                    self.listen()
                case .success(.data(let data)):
                    self.handle(String(decoding: data, as: UTF8.self))
                    self.listen()
                case .success:
                    self.listen()
                case .failure(let error):
                    self.socketFailed(error)
                }
            }
        }
    }

    private func socketFailed(_ error: Error) {
        if state == .connecting && !relay && channel?.readyState != .open {
            fail("cannot reach the server (\(error.localizedDescription))")
        } else if relay {
            fail("lost the server")
        }
    }

    private func handle(_ text: String) {
        guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = message["type"] as? String else { return }
        let data = message["data"] as? [String: Any]
        switch type {
        case "peer" where forceRelay:
            useRelay(tell: true, why: "asked for in Settings")
        case "peer":
            waitForDirect()
            if isHost { makeOffer() }
        case "relay":
            if let text = message["data"] as? String, let bytes = Data(base64Encoded: text) { inbox.append(bytes) }
        case "use-relay":
            useRelay(tell: false, why: "the other player asked")
        case "signal" where !relay:
            if let description = data?["description"] as? [String: Any] {
                takeDescription(description)
            } else if let candidate = data?["candidate"] as? [String: Any] {
                takeCandidate(candidate)
            }
        case "peer-left":
            peerGone = true
            if relay || state == .connecting { fail("the other player left") }
        case "error":
            fail(message["message"] as? String ?? "the server refused")
        default:
            break
        }
    }

    // ---- WebRTC -------------------------------------------------------------

    private func makeOffer() {
        guard let pc = peerConnection else { return }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        pc.offer(for: constraints) { [weak self] sdp, error in
            DispatchQueue.main.async {
                guard let self, let sdp, error == nil else {
                    self?.log("link: offer failed: \(error?.localizedDescription ?? "?")")
                    return
                }
                pc.setLocalDescription(sdp) { error in
                    DispatchQueue.main.async {
                        if let error { self.log("link: \(error.localizedDescription)"); return }
                        self.signal(["description": Self.json(sdp)])
                    }
                }
            }
        }
    }

    private func takeDescription(_ json: [String: Any]) {
        guard let pc = peerConnection, let type = json["type"] as? String, let sdp = json["sdp"] as? String else { return }
        let description = RTCSessionDescription(type: RTCSessionDescription.type(for: type), sdp: sdp)
        pc.setRemoteDescription(description) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error { self.log("link: \(error.localizedDescription)"); return }
                guard description.type == .offer else { return }
                let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
                pc.answer(for: constraints) { answer, error in
                    DispatchQueue.main.async {
                        guard let answer, error == nil else { return }
                        pc.setLocalDescription(answer) { error in
                            DispatchQueue.main.async {
                                if error == nil { self.signal(["description": Self.json(answer)]) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func takeCandidate(_ json: [String: Any]) {
        // A browser's last, empty candidate only means "no more".
        guard let sdp = json["candidate"] as? String, !sdp.isEmpty else { return }
        let index = (json["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: index, sdpMid: json["sdpMid"] as? String)
        peerConnection?.add(candidate) { [weak self] error in
            if let error { DispatchQueue.main.async { self?.log("link: \(error.localizedDescription)") } }
        }
    }

    private static func json(_ sdp: RTCSessionDescription) -> [String: Any] {
        ["type": RTCSessionDescription.string(for: sdp.type), "sdp": sdp.sdp]
    }

    private func attach(_ dc: RTCDataChannel) {
        channel = dc
        dc.delegate = self
    }

    private func waitForDirect() {
        directTimer?.invalidate()
        directTimer = Timer.scheduledTimer(withTimeInterval: Self.directWait, repeats: false) { [weak self] _ in
            if self?.state == .connecting { self?.useRelay(tell: true, why: "no direct connection") }
        }
    }

    // Both sides end up here, whichever noticed first: game messages then go
    // through the server, which phones on cellular networks often need.
    private func useRelay(tell: Bool, why: String) {
        guard !relay, state != .closed else { return }
        guard socket?.state == .running else {
            fail(why)
            return
        }
        relay = true
        directTimer?.invalidate()
        if tell { post(["type": "use-relay"]) }
        log("link: going through the server (\(why))")
        state = .open
        channel?.close()
        peerConnection?.close()
    }

    private func fail(_ why: String) {
        if state != .closed { log("link: closed (\(why))") }
        state = .closed
        directTimer?.invalidate()
    }

    fileprivate func channelOpened() {
        guard !relay else { return }
        directTimer?.invalidate()
        state = .open
        log("link: open (direct)")
    }

    fileprivate func channelClosed() {
        guard !relay, state != .closed else { return }
        if peerGone { fail("the other player left") } else { useRelay(tell: true, why: "the direct connection dropped") }
    }

    fileprivate func connectionChanged(_ newState: RTCPeerConnectionState) {
        guard !relay else { return }
        if newState == .failed || (newState == .disconnected && state == .open) {
            useRelay(tell: true, why: "direct connection \(newState == .failed ? "failed" : "disconnected")")
        }
    }
}

extension LinkSession: RTCPeerConnectionDelegate {
    func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        var json: [String: Any] = ["candidate": candidate.sdp, "sdpMLineIndex": candidate.sdpMLineIndex]
        if let mid = candidate.sdpMid { json["sdpMid"] = mid }
        DispatchQueue.main.async { self.signal(["candidate": json]) }
    }

    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { self.connectionChanged(newState) }
    }

    func peerConnection(_ pc: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        DispatchQueue.main.async { if !self.isHost { self.attach(dataChannel) } }
    }

    func peerConnection(_ pc: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
}

extension LinkSession: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        let state = dataChannel.readyState
        DispatchQueue.main.async {
            // The guest's channel may already be open when it is handed over.
            if state == .open { self.channelOpened() } else if state == .closed { self.channelClosed() }
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let bytes = buffer.data
        DispatchQueue.main.async { self.inbox.append(bytes) }
    }
}
