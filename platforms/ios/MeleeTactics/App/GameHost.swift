// SPDX-License-Identifier: GPL-3.0-or-later
// The app's half of melee_host.h: the callbacks the game calls, and the start-up
// that gets it a disc and a screen. The twin of the page's shell.mjs.
import MeleeCore
import os
import UIKit

final class GameHost {
    static let shared = GameHost()

    let link = LinkManager()
    private var welcomeWindow: UIWindow?
    private var screen: GameViewController?
    private var disc: URL?
    private var launchedPortrait = false
    private var discPath: UnsafeMutablePointer<CChar>?
    private let logger = Logger(subsystem: "com.benrasmussen.meleetactics", category: "app")

    private init() {
        link.log = { [logger] in logger.notice("\($0, privacy: .public)") }
        link.presenter = { [weak self] in self?.screen }
    }

    /// Called from main before the game starts.
    func install() {
        Settings.registerDefaults()
        // A launch that never reached the game: start this one at the default
        // resolution, in case the saved one was the cause.
        if Settings.bootPending {
            Settings.forgetRenderScale()
            logger.notice("The last launch never reached the game; back to the default resolution.")
        }
        for (name, value) in Settings.environment { setenv(name, value, 1) }
        MeleeCoreSetStartRenderScale(Settings.renderScale)
        MeleeCoreSetCallbacks(&Self.callbacks)
    }

    // ---- start-up -----------------------------------------------------------

    fileprivate func chooseDisc() -> UnsafePointer<CChar>? {
        // How the phone is held before SDL's window turns it to landscape.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        launchedPortrait = scene?.effectiveGeometry.interfaceOrientation.isPortrait ?? false
        if let remembered = DiscStore.remembered() {
            return start(with: remembered)
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            logger.error("No window scene to ask for the disc in")
            return nil
        }
        let window = UIWindow(windowScene: scene)
        let welcome = WelcomeViewController()
        welcome.invited = link.hasPendingInvite
        var chosen: URL?
        welcome.onDisc = { chosen = $0 }
        window.rootViewController = welcome
        window.windowLevel = .normal + 2 // over SDL's launch screen
        window.makeKeyAndVisible()
        welcomeWindow = window
        // The game has not started yet; run the app's events here until the
        // player has a disc, as SDL's own event pump will once it has.
        while chosen == nil {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        return start(with: chosen!)
    }

    private func start(with url: URL) -> UnsafePointer<CChar>? {
        disc = url
        free(discPath)
        discPath = strdup(url.path)
        Settings.bootPending = true
        logger.notice("Disc: \(url.lastPathComponent, privacy: .public)")
        return UnsafePointer(discPath)
    }

    fileprivate func attach(_ pointer: UnsafeMutableRawPointer?) {
        guard let pointer else { return }
        let window = Unmanaged<UIWindow>.fromOpaque(pointer).takeUnretainedValue()
        guard let game = window.rootViewController else { return }
        let screen = GameViewController(game: game)
        window.rootViewController = nil
        window.rootViewController = screen
        window.makeKeyAndVisible()
        // The app, not SDL, decides the orientations from here on. SDL's
        // window came up landscape; turn back if the phone was held upright.
        screen.setNeedsUpdateOfSupportedInterfaceOrientations()
        if launchedPortrait, let scene = window.windowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [logger] error in
                logger.error("Could not turn to portrait: \(error.localizedDescription, privacy: .public)")
            }
        }
        self.screen = screen
        welcomeWindow?.isHidden = true
        welcomeWindow = nil
        #if DEBUG
        // `-debugPad "A,D,A"` at launch: those pad presses (A B S=start U D L
        // R) a second and a half apart once the menus are up, for reaching a
        // screen in the simulator without touch input.
        if let script = UserDefaults.standard.string(forKey: "debugPad") {
            let bits: [Character: UInt16] = ["A": Pad.a, "B": Pad.b, "S": Pad.start, "U": Pad.up,
                                             "D": Pad.down, "L": Pad.left, "R": Pad.right]
            for (i, key) in script.split(separator: ",").enumerated() {
                guard let first = key.first, let bit = bits[first] else { continue }
                let at = DispatchTime.now() + 6 + Double(i) * 1.5
                DispatchQueue.main.asyncAfter(deadline: at) { MeleeCoreSetPad(bit) }
                DispatchQueue.main.asyncAfter(deadline: at + 0.1) { MeleeCoreSetPad(0) }
            }
        }
        #endif
        if let disc {
            DispatchQueue.global(qos: .utility).async {
                let icons = StockIcons.load(from: disc)
                let art = SelectScreenArt.load(from: disc)
                DispatchQueue.main.async {
                    screen.picker.icons = icons ?? [:]
                    screen.picker.art = art ?? SelectScreenArt()
                }
            }
        }
    }

    /// The game is drawing its menus: this launch worked.
    private func reachedGame() {
        if Settings.bootPending { Settings.bootPending = false }
        screen?.startupDone()
    }

    // ---- the pick panel and fighter menus -----------------------------------

    fileprivate func plan(visible: Bool, title: String, sub: String, labels: [String], icons: [String],
                          cursor: Int) -> Bool {
        reachedGame()
        guard let screen else { return false }
        if visible {
            screen.plan.show(title: title, sub: sub, labels: labels, icons: icons, cursor: cursor)
        } else {
            screen.plan.hide()
        }
        return true
    }

    fileprivate func fighters(mode: Int, p1: Int, p2: Int, rows: [String]) {
        reachedGame()
        #if DEBUG
        // `-pickerPreview 1` (or 2) at launch: that fighter menu at once, for
        // checking its layout without going through the game's menus.
        let preview = UserDefaults.standard.integer(forKey: "pickerPreview")
        if preview != 0 {
            screen?.picker.show(mode: preview, p1: 2, p2: -1, rows: preview == 2 ? ["SHARE INVITE", "READY"] : [])
            return
        }
        #endif
        screen?.picker.show(mode: mode, p1: p1, p2: p2, rows: rows)
    }

    // ---- the C side -----------------------------------------------------------

    private static func strings(_ list: UnsafePointer<UnsafePointer<CChar>?>?, _ count: Int32) -> [String] {
        guard let list else { return [] }
        return (0..<Int(count)).map { list[$0].map { String(cString: $0) } ?? "" }
    }

    private static func copy(_ text: String, to out: UnsafeMutablePointer<CChar>?, cap: Int32) {
        guard let out, cap > 0 else { return }
        // Whole characters only, so a cut never splits a UTF-8 sequence.
        var fitted = ""
        for character in text {
            if fitted.utf8.count + character.utf8.count > Int(cap) - 1 { break }
            fitted.append(character)
        }
        let bytes = Array(fitted.utf8)
        out.withMemoryRebound(to: UInt8.self, capacity: Int(cap)) { o in
            for (i, byte) in bytes.enumerated() { o[i] = byte }
            o[bytes.count] = 0
        }
    }

    private static var callbacks = MeleeHostCallbacks(
        choose_disc: { shared.chooseDisc() },
        attach: { shared.attach($0) },
        plan: { visible, title, sub, labels, icons, count, cursor in
            shared.plan(visible: visible != 0, title: title.map { String(cString: $0) } ?? "",
                        sub: sub.map { String(cString: $0) } ?? "", labels: strings(labels, count),
                        icons: icons.map { strings($0, count) } ?? [], cursor: Int(cursor)) ? 1 : 0
        },
        fighters: { mode, p1, p2, rows, count in
            shared.fighters(mode: Int(mode), p1: Int(p1), p2: Int(p2), rows: strings(rows, count))
        },
        link_host: { name, open in
            shared.link.host(name: name.map { String(cString: $0) } ?? "", open: open != 0) ? 1 : 0
        },
        link_join: { room in shared.link.join(room: room.map { String(cString: $0) } ?? "") ? 1 : 0 },
        link_refresh: { shared.link.refresh() },
        link_lobby_count: { shared.link.lobbies.map { Int32($0.count) } ?? -1 },
        link_lobby: { index, room, roomCap, name, nameCap in
            guard let lobbies = shared.link.lobbies, Int(index) < lobbies.count else { return }
            copy(lobbies[Int(index)].room, to: room, cap: roomCap)
            copy(lobbies[Int(index)].name, to: name, cap: nameCap)
        },
        link_room: { out, cap in copy(shared.link.room, to: out, cap: cap) },
        link_invite_url: { out, cap in copy(shared.link.inviteURL?.absoluteString ?? "", to: out, cap: cap) },
        link_share_invite: { shared.link.shareInvite() ? 1 : 0 },
        link_take_invite: { out, cap in
            let room = shared.link.takeInvite()
            guard !room.isEmpty else { return 0 }
            copy(room, to: out, cap: cap)
            return 1
        },
        link_state: { shared.link.state },
        link_is_host: { shared.link.isHost ? 1 : 0 },
        link_send: { message, length in
            guard let message, length > 0 else { return 0 }
            return shared.link.send(Data(bytes: message, count: Int(length))) ? 1 : 0
        },
        link_recv: { buffer, cap in
            guard let bytes = shared.link.receive() else { return 0 }
            guard bytes.count <= Int(cap), let buffer else { return -1 }
            bytes.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: bytes.count)
            return Int32(bytes.count)
        },
        link_close: { shared.link.close() },
        render_scale_changed: { scale in Settings.renderScale = scale },
        match: { active in shared.screen?.inMatch = active != 0 },
        status: { text, tone in
            shared.screen?.statusPill.show(text.map { String(cString: $0) } ?? "", tone: StatusTone(rawValue: Int(tone)) ?? .none)
        }
    )
}
