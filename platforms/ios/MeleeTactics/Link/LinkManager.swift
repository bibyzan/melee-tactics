// SPDX-License-Identifier: GPL-3.0-or-later
// Melee Tactics' link to the other player, driven from the game's own menus
// through melee_host.c, as link.mjs is driven through link_web.c:
//   host(name)  open a lobby others can find; this side is P1
//   join(room)  join one from lobbies
//   refresh()   fetch the open lobbies; lobbies is the latest list or nil
//   state       0 none, 1 connecting, 2 open, 3 closed
//   send/recv   one whole message each
//   close()     end the session
// It talks to the same lobby server as the browser page, so the players can
// be on a phone, a browser or both.
import UIKit
import WebRTC

struct Lobby: Decodable {
    let room: String
    let name: String
}

final class LinkManager {
    static let openURLNotification = Notification.Name("MeleeTacticsOpenURL")

    private(set) var session: LinkSession?
    private(set) var lobbies: [Lobby]?
    private var refreshing = false
    private var pendingInvite: String
    private var iceServers: [RTCIceServer] = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
    var log: (String) -> Void = { print($0) }
    /// Where the share sheet is presented from.
    var presenter: () -> UIViewController? = { nil }

    var server: URL { Settings.server }

    init() {
        pendingInvite = ""
        // An invite link opened the app, now or while it runs. Posted on the
        // main thread by InviteURLBridge.m; taken at once (no queue), so an
        // invite that launched the app is seen before the welcome screen.
        NotificationCenter.default.addObserver(forName: Self.openURLNotification, object: nil, queue: nil) { [weak self] note in
            if let url = note.object as? URL, let room = Self.room(fromInvite: url) {
                self?.log("link: invited to lobby \(room)")
                self?.pendingInvite = room
            }
        }
        fetchIceServers()
    }

    var hasPendingInvite: Bool { !pendingInvite.isEmpty }

    /// The room in meleetactics://join/ROOM or https://server/?join=ROOM.
    static func room(fromInvite url: URL) -> String? {
        var room = ""
        if url.scheme == "meleetactics" {
            room = url.host == "join" ? url.lastPathComponent : (url.host ?? "")
        }
        if let join = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "join" }) {
            room = join.value ?? ""
        }
        room = room.uppercased()
        return room.range(of: "^[A-Z0-9]{4,12}$", options: .regularExpression) != nil ? room : nil
    }

    // The page server lists TURN servers for players behind strict NATs.
    private func fetchIceServers() {
        let url = server.appendingPathComponent("config")
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = json["iceServers"] as? [[String: Any]] else { return }
            let servers: [RTCIceServer] = list.compactMap { entry in
                let urls = (entry["urls"] as? [String]) ?? (entry["urls"] as? String).map { [$0] } ?? []
                guard !urls.isEmpty else { return nil }
                return RTCIceServer(urlStrings: urls, username: entry["username"] as? String,
                                    credential: entry["credential"] as? String)
            }
            DispatchQueue.main.async { if !servers.isEmpty { self?.iceServers = servers } }
        }.resume()
    }

    private static func roomCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var bytes = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }

    // ---- the game's side --------------------------------------------------

    var state: Int32 { session.map { $0.state.rawValue } ?? 0 }
    var isHost: Bool { session?.isHost ?? false }
    var room: String { session?.room ?? "" }

    func host(name: String, open: Bool) -> Bool {
        session?.close()
        session = LinkSession(server: server, room: Self.roomCode(), host: true, name: name, open: open,
                              iceServers: iceServers, forceRelay: Settings.forceRelay, log: log)
        log("link: hosting \(open ? "an open" : "a closed") lobby \(room)")
        return true
    }

    func join(room: String) -> Bool {
        session?.close()
        session = LinkSession(server: server, room: room, host: false, name: "", open: true,
                              iceServers: iceServers, forceRelay: Settings.forceRelay, log: log)
        log("link: joining lobby \(room)")
        return true
    }

    func close() {
        session?.close()
        session = nil
    }

    func send(_ bytes: Data) -> Bool { session?.send(bytes) ?? false }
    func receive() -> Data? { session?.receive() }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        var request = URLRequest(url: server.appendingPathComponent("lobbies"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let list = data.flatMap { try? JSONDecoder().decode([Lobby].self, from: $0) } ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                self.lobbies = list.filter { $0.room != self.session?.room }
                self.refreshing = false
            }
        }.resume()
    }

    // ---- invites ------------------------------------------------------------

    /// The link that joins the hosted room: the lobby server's page, so a
    /// friend without the app can join from a browser, and one with it opens
    /// the app (a universal link).
    var inviteURL: URL? {
        guard let session, session.isHost else { return nil }
        var url = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "join", value: session.room)]
        return url.url
    }

    /// The share sheet, from the lobby's Share row.
    func shareInvite() -> Bool {
        guard let url = inviteURL, let presenter = presenter() else { return false }
        let text = "Play me in Melee Tactics! Tap to join my lobby:"
        let sheet = UIActivityViewController(activityItems: [text, url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY,
                                                                 width: 0, height: 0)
        presenter.present(sheet, animated: true)
        return true
    }

    /// The lobby an invite link asked for, once: the game joins it.
    func takeInvite() -> String {
        defer { pendingInvite = "" }
        return pendingInvite
    }
}
