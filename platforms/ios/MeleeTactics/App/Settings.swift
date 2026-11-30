// SPDX-License-Identifier: GPL-3.0-or-later
// The app's settings: the ones a player changes in the iOS Settings app
// (Settings.bundle) and the ones the game remembers itself.
import Foundation

enum Settings {
    private static let defaults = UserDefaults.standard
    static let defaultServer = URL(string: "https://melee-tactics.fly.dev/")!

    static func registerDefaults() {
        defaults.register(defaults: [
            "server": defaultServer.absoluteString,
            "force_relay": true,
            "forget_disc": false,
            "environment": "",
        ])
    }

    /// The lobby server (server/), the same one the browser page is served
    /// from, so phones and browsers find each other.
    static var server: URL {
        var text = (defaults.string(forKey: "server") ?? "").trimmingCharacters(in: .whitespaces)
        if !text.contains("://") { text = "https://" + text }
        if !text.hasSuffix("/") { text += "/" }
        return URL(string: text).flatMap { $0.host == nil ? nil : $0 } ?? defaultServer
    }

    /// Go through the server (the default): it connects at once, and only the
    /// picks cross it. Off tries a direct WebRTC channel first (the page's ?direct=1).
    static var forceRelay: Bool { defaults.bool(forKey: "force_relay") }

    /// Set in the Settings app to choose another disc on the next launch.
    static var forgetDisc: Bool {
        get { defaults.bool(forKey: "forget_disc") }
        set { defaults.set(newValue, forKey: "forget_disc") }
    }

    /// MELEE_* switches (docs/testing.md), "NAME=VALUE" separated by spaces,
    /// as the page takes them from its query string.
    static var environment: [(String, String)] {
        (defaults.string(forKey: "environment") ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," })
            .compactMap { pair in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, parts[0].range(of: "^MELEE_[A-Z0-9_]+$", options: .regularExpression) != nil else {
                    return nil
                }
                return (parts[0], parts[1])
            }
    }

    // The upscale: the game draws Melee's 640x480 frame at this multiple. The
    // RESOLUTION row in the game's menu sets it; 2x unless changed.
    static var renderScale: Float {
        get {
            let saved = defaults.float(forKey: "render_scale")
            return (1...4).contains(saved) ? saved : 2
        }
        set { defaults.set(newValue, forKey: "render_scale") }
    }

    /// A launch that never reached the game leaves this behind; the next one
    /// then drops a saved resolution, in case that was the cause (the page's
    /// melee-boot-pending).
    static var bootPending: Bool {
        get { defaults.bool(forKey: "boot_pending") }
        set { defaults.set(newValue, forKey: "boot_pending") }
    }

    static func forgetRenderScale() { defaults.removeObject(forKey: "render_scale") }
}
