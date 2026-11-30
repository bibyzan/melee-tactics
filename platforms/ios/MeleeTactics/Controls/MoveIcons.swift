// SPDX-License-Identifier: GPL-3.0-or-later
// A pick as pictures: each step of the move as a sticker of the fighter doing
// it (rendered by the game on this device, src/melee/tactics/tacticsicons.c)
// on the colour of the GameCube button it is put in with. The twins of the
// Android app's MoveIcons.kt and touch.mjs moveTile.
import UIKit

enum MoveIcons {
    /// The game's icon string for a pick (tactics_OptionIcon): parts split by
    /// \u{1e}, each a button letter, the stick's way (F B U D, - none) and the
    /// sticker's file; "W-" for waiting.
    struct Part {
        let button: Character
        let direction: Character
        let path: String
        /// The loop frame it rests on between plays (the bake's pick).
        var key: Int? = nil
    }

    static func parts(_ icon: String) -> [Part] {
        icon.split(separator: "\u{1e}").compactMap { part in
            let chars = Array(part)
            guard chars.count >= 2 else { return nil }
            // The sticker's file, with its key frame after a '#': "...05.png#6".
            let file = String(chars.dropFirst(2))
            if let hash = file.lastIndex(of: "#"), let key = Int(file[file.index(after: hash)...]) {
                return Part(button: chars[0], direction: chars[1], path: String(file[..<hash]), key: key)
            }
            return Part(button: chars[0], direction: chars[1], path: file)
        }
    }

    /// The input as the game names it: "A →" is side A, "B ↑" up B. The
    /// shoulders and sticks go unlettered: the colour says them.
    static func badge(_ part: Part) -> String? {
        let arrow: String? = switch part.direction {
        case "F": "→"
        case "B": "←"
        case "U": "↑"
        case "D": "↓"
        default: nil
        }
        let letter: String? = switch part.button {
        case "A", "B", "Z": String(part.button)
        case "C": "C"
        default: nil
        }
        switch (letter, arrow) {
        case let (l?, a?): return "\(l)\(a)"
        case let (l?, nil): return l
        case let (nil, a?): return a
        default: return nil
        }
    }

    /// GameCube colours: A green, B red, Z purple, the C-stick yellow, the
    /// shoulders grey, X/Y light grey, the control stick dark grey.
    static func colour(_ button: Character) -> UIColor {
        switch button {
        case "A": return UIColor(hex: 0x1aa86e)
        case "B": return UIColor(hex: 0xd8413a)
        case "Z": return UIColor(hex: 0x7656d0)
        case "C": return UIColor(hex: 0xe9b417)
        case "R": return UIColor(hex: 0x8c8c9c)
        case "X": return UIColor(hex: 0xc9c9d6)
        case "S": return UIColor(hex: 0x55556a)
        default: return UIColor(hex: 0x3c3c4c)
        }
    }

    /// Seconds per loop frame.
    static let frameTime = 0.045

    /// The baked loops, by file, cut into frames, so redrawn tiles reuse them.
    private static let strips = NSCache<NSString, NSArray>()

    /// A step's frames: its strip (a PNG the bake saved on this device),
    /// square frames side by side.
    static func frames(_ path: String) -> [UIImage] {
        guard !path.isEmpty else { return [] }
        if let cached = strips.object(forKey: path as NSString) as? [UIImage] { return cached }
        guard let strip = UIImage(contentsOfFile: path)?.cgImage, strip.height > 0 else { return [] }
        let side = strip.height
        let frames = (0..<max(strip.width / side, 1)).compactMap { k in
            strip.cropping(to: CGRect(x: k * side, y: 0, width: side, height: side)).map { UIImage(cgImage: $0) }
        }
        strips.setObject(frames as NSArray, forKey: path as NSString)
        return frames
    }

    /// A pick's loop: each step's frames in turn, the last held a moment.
    /// Where a pick's loop rests: its last step's key frame (the throw, not
    /// the grab), else that step's middle.
    static func still(_ parts: [Part]) -> Int {
        guard let last = parts.last else { return 0 }
        let before = parts.dropLast().reduce(0) { $0 + frames($1.path).count }
        let count = frames(last.path).count
        return before + min(last.key ?? count / 2, max(count - 1, 0))
    }

    static func frames(_ parts: [Part]) -> [UIImage] {
        let all = parts.flatMap { frames($0.path) }
        guard let last = all.last else { return [] }
        return all + Array(repeating: last, count: 2)
    }
}

/// A pick's loop: every step's frames in turn (a grab, then its throw), on
/// the first step's button colour, with each step's input in the corner.
final class MoveIconView: UIView {
    private let parts: [MoveIcons.Part]
    private let picture = UIImageView()
    /// The loop's frames; between turns it rests on the move's key frame.
    let frames: [UIImage]
    private let stillIndex: Int
    private var still: UIImage? { frames.isEmpty ? nil : frames[min(stillIndex, frames.count - 1)] }

    init(parts: [MoveIcons.Part]) {
        self.parts = parts
        frames = MoveIcons.frames(parts)
        stillIndex = MoveIcons.still(parts)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        // On its tile, which wears the button's colour.
        backgroundColor = .clear
        picture.image = still
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        if parts.first?.button == "W" {
            // Waiting: no move, an hourglass.
            let symbol = UIImageView(image: UIImage(systemName: "hourglass"))
            symbol.tintColor = .white
            symbol.contentMode = .scaleAspectFit
            symbol.translatesAutoresizingMaskIntoConstraints = false
            addSubview(symbol)
            NSLayoutConstraint.activate([
                symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
                symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
                symbol.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.45),
                symbol.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.45),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows loop frame k (past the end: the still).
    func show(frame k: Int) {
        picture.image = k < frames.count ? frames[k] : still
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds.insetBy(dx: bounds.width * 0.03, dy: bounds.height * 0.03)
    }
}

/// A pick as a tile: its loop, raised like the other buttons, with the move's
/// name under it.
final class MoveTile: RaisedButton {
    let parts: [MoveIcons.Part]
    let loop: MoveIconView
    private let name = UILabel()
    /// The input ("A→", "Z›↑") in a white pill in the top-left corner.
    private let badge = UILabel()

    /// The name under the loop: "Forward Air"; "Grab › Up Throw" for the
    /// two-step moves. Intents ("Attack:") are the tile's to show, not say.
    static func name(_ label: String, steps: Int) -> String {
        let (intent, move, _) = Roster.split(label: label)
        if steps > 1, let intent, label.contains(">") {
            return "\(intent) › \(move)"
        }
        return move
    }

    init(icon: String, label: String) {
        parts = MoveIcons.parts(icon)
        loop = MoveIconView(parts: parts)
        super.init(style: .row)
        // No intent stripe: the whole tile wears the button's colour.
        tint = .clear
        faceColour = MoveIcons.colour(parts.first?.button ?? "W")
        accessibilityLabel = label
        loop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(loop)
        name.text = Self.name(label, steps: parts.count)
        name.textAlignment = .center
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.55
        name.isUserInteractionEnabled = false
        name.translatesAutoresizingMaskIntoConstraints = false
        addSubview(name)
        let inputs = parts.compactMap(MoveIcons.badge)
        if !inputs.isEmpty {
            badge.text = inputs.joined(separator: "›")
            badge.textAlignment = .center
            badge.backgroundColor = .white
            badge.textColor = MoveIcons.colour(parts.first?.button ?? "W").lighter(-0.45)
            badge.layer.cornerCurve = .continuous
            badge.clipsToBounds = true
            badge.isUserInteractionEnabled = false
            addSubview(badge)
        }
        NSLayoutConstraint.activate([
            loop.centerXAnchor.constraint(equalTo: centerXAnchor),
            loop.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            loop.bottomAnchor.constraint(equalTo: name.topAnchor, constant: 0),
            loop.widthAnchor.constraint(equalTo: loop.heightAnchor),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            name.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(5 + lipHeight)),
            name.heightAnchor.constraint(equalTo: heightAnchor, multiplier: Self.nameShare),
        ])
        paint()
    }

    /// The name's share of the tile's height.
    static let nameShare: CGFloat = 0.2

    override func layoutSubviews() {
        super.layoutSubviews()
        name.font = Theme.font(max(bounds.height * Self.nameShare * 0.78, 10), .bold)
        let size = max(bounds.height * 0.24, 14)
        badge.font = Theme.font(size * 0.78, .black)
        let width = badge.intrinsicContentSize.width + size * 0.55
        badge.frame = CGRect(x: 5, y: 5, width: min(width, bounds.width - 10), height: size)
        badge.layer.cornerRadius = size / 2
        bringSubviewToFront(badge)
    }

    override func paint() {
        super.paint()
        // Dark ink on the light buttons (X/Y), white on the rest.
        let light = parts.first?.button == "X"
        name.textColor = light ? UIColor(hex: 0x24242e) : .white
        name.shadowColor = light ? nil : UIColor.black.withAlphaComponent(0.35)
        name.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Width per height: a little wider than the loop, for the name.
    var aspect: CGFloat { 1.15 }
}

/// Tiles in centred rows of a fixed height, as many to a row as fit.
final class TileFlow: UIView {
    var tiles: [MoveTile] = [] {
        didSet {
            oldValue.forEach { $0.removeFromSuperview() }
            tiles.forEach(addSubview)
            setNeedsLayout()
            turn = 0
            step = 0
            timer?.invalidate()
            timer = tiles.isEmpty ? nil : Timer.scheduledTimer(withTimeInterval: MoveIcons.frameTime, repeats: true) {
                [weak self] _ in self?.tick()
            }
        }
    }

    /// The tiles take turns: one plays its loop while the rest rest on their
    /// key frames, so the row reads as pictures, not a flicker; a picked
    /// tile plays on.
    private var timer: Timer?
    private var turn = 0
    private var step = 0
    /// Rest frames between one tile's turn and the next.
    private static let pause = 1

    private func tick() {
        guard window != nil, !tiles.isEmpty else { return }
        if let chosen = tiles.first(where: { $0.isChosen }) {
            for tile in tiles where tile !== chosen { tile.loop.show(frame: .max) }
            let n = chosen.loop.frames.count + Self.pause
            chosen.loop.show(frame: step % max(n, 1))
            step += 1
            return
        }
        turn %= tiles.count
        let loop = tiles[turn].loop
        loop.show(frame: step)
        step += 1
        if step >= loop.frames.count + Self.pause {
            loop.show(frame: .max)
            step = 0
            turn += 1
        }
    }

    deinit { timer?.invalidate() }
    var tileHeight: CGFloat = 76
    var gap: CGFloat = 8

    /// The rows the tiles take at a width (each row's indices).
    func rows(width: CGFloat) -> [[Int]] {
        var rows: [[Int]] = [[]]
        var used: CGFloat = 0
        for (i, tile) in tiles.enumerated() {
            let w = tile.aspect * tileHeight
            if !rows[rows.count - 1].isEmpty && used + gap + w > width {
                rows.append([])
                used = 0
            }
            used += (rows[rows.count - 1].isEmpty ? 0 : gap) + w
            rows[rows.count - 1].append(i)
        }
        return rows
    }

    func height(width: CGFloat) -> CGFloat {
        let n = CGFloat(rows(width: width).count)
        return n * tileHeight + max(n - 1, 0) * gap
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let lines = rows(width: bounds.width)
        let total = height(width: bounds.width)
        var y = (bounds.height - total) / 2
        for line in lines {
            let widths = line.map { tiles[$0].aspect * tileHeight }
            let rowWidth = widths.reduce(0, +) + CGFloat(max(line.count - 1, 0)) * gap
            var x = (bounds.width - rowWidth) / 2
            for (k, i) in line.enumerated() {
                tiles[i].frame = CGRect(x: x, y: y, width: widths[k], height: tileHeight)
                x += widths[k] + gap
            }
            y += tileHeight + gap
        }
    }
}
