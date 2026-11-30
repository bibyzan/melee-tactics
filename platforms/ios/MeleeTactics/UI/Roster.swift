// SPDX-License-Identifier: GPL-3.0-or-later
// Melee's roster and the pick intents' colours, as touch.mjs has them.
import UIKit

struct Fighter {
    let kind: Int // the engine's CharacterKind; -1 is Random
    let name: String
    let colour: UIColor
}

enum Roster {
    // In Melee's own select-screen order, with a short name that fits a tile
    // and a colour for its stripe. The Ice Climbers are left out: Melee
    // Tactics cannot drive the pair.
    static let fighters: [Fighter] = [
        (22, "Dr. Mario", 0xe8e8f0), (8, "Mario", 0xe0403a), (7, "Luigi", 0x3cb850),
        (5, "Bowser", 0x6a9a30), (12, "Peach", 0xf08cc0), (17, "Yoshi", 0x58c858),
        (1, "DK", 0x9a5a2a), (0, "Falcon", 0xc03040), (25, "Ganon", 0x5a3a7a),
        (20, "Falco", 0x4a70d0), (2, "Fox", 0xd89a40), (11, "Ness", 0xe05050),
        (4, "Kirby", 0xf4a0c0), (16, "Samus", 0xe07020), (18, "Zelda", 0xd0a0e0),
        (19, "Sheik", 0x6070b0), (6, "Link", 0x40a040), (21, "Y. Link", 0x70c050),
        (24, "Pichu", 0xf0e070), (13, "Pikachu", 0xf0d030), (15, "Jiggly", 0xf8b0d0),
        (10, "Mewtwo", 0xa080c0), (3, "G&W", 0x404040), (9, "Marth", 0x3a5ac0),
        (23, "Roy", 0xc04030),
    ].map { Fighter(kind: $0.0, name: $0.1, colour: UIColor(hex: $0.2)) }

    static let random = Fighter(kind: -1, name: "Random", colour: UIColor(hex: 0xe0b030))

    static func name(of kind: Int) -> String {
        kind < 0 ? "Random" : fighters.first { $0.kind == kind }?.name ?? ""
    }

    // A stripe colour for each kind of pick, so the rock-paper-scissors reads
    // at a glance: the part of the label before ':' or '>'.
    static let intentColours: [String: UInt32] = [
        "Attack": 0xe0503a, "Smash": 0xff7a1a, "Dash in": 0xe0503a, "Anti-air": 0xf0a030,
        "Grab": 0xa060e0, "Shield": 0x40a0f0, "Jump in": 0x40c070, "Back off": 0x9a9ab4, "Zone": 0xf0d040,
        "Air Dodge": 0x40a0f0, "Jump Away": 0x9a9ab4, "Drift Away": 0x9a9ab4, "Fight back": 0xe0503a,
        "Juggle": 0x40c070, "Cover": 0xf0a030, "Wait": 0x6a6a80,
        "Stand Up": 0x9a9ab4, "Roll In": 0x40c070, "Roll Away": 0x9a9ab4, "Get-up Attack": 0xe0503a,
        "Stay Down": 0x6a6a80,
    ]

    /// "Attack: Down Tilt" and "Grab > Up Throw" alike: the intent and the move.
    static func split(label: String) -> (intent: String?, move: String, tint: UIColor) {
        let intent = label.split(whereSeparator: { $0 == ":" || $0 == ">" }).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let tint = UIColor(hex: intentColours[intent] ?? 0x8a8aa0)
        if let range = label.range(of: #"^(.+?)(?::\s*|\s+>\s+)(.+)$"#, options: .regularExpression),
           range == label.startIndex..<label.endIndex {
            let separator = label.range(of: #"(?::\s*|\s+>\s+)"#, options: .regularExpression)!
            return (String(label[..<separator.lowerBound]), String(label[separator.upperBound...]), tint)
        }
        return (nil, label, tint)
    }
}
