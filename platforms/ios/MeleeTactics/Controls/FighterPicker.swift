// SPDX-License-Identifier: GPL-3.0-or-later
// The fighter menus (melee_host.c mirrors which one is up), laid out like
// Melee's own character select screen: one grid of every fighter in Melee's
// order, each player's puck sitting on their choice, and a card per player
// below it. Drag a puck onto a fighter to choose it; a tap on a fighter moves
// the puck touched last. Against the CPU there are two pucks with Back and
// Fight; online, one, with the lobby's other rows as buttons.
//
// Portrait: all of it below the menu, under the picture. Landscape: the grid
// in the left band, the cards and buttons in the right.
import MeleeCore
import UIKit

final class FighterPicker {
    let left = PanelView()
    let right = PanelView()
    /// The stock icons, for whatever the select screen's own art lacks.
    var icons: [Int: UIImage] = [:] { didSet { artChanged() } }
    /// Melee's grid icons and portraits (SelectScreenArt).
    var art = SelectScreenArt() { didSet { artChanged() } }

    private func artChanged() {
        grid.setArt(plates: art.icons, stock: icons)
        redraw()
    }

    private func portrait(_ kind: Int) -> UIImage? { art.portraits[kind] ?? icons[kind] }
    var landscape = true { didSet { if landscape != oldValue { redraw() } } }
    /// Called when a menu is up or not, so the controls can make way.
    var onVisible: (Bool) -> Void = { _ in }
    private var last: (mode: Int, p1: Int, p2: Int, rows: [String]) = (0, -1, -1, [])
    private let grid = SelectGrid()

    var isShowing: Bool { last.mode != 0 }

    init() {
        left.isHidden = true
        right.isHidden = true
        // Over the menu's backdrop, which fills the screen.
        for panel in [left, right] { panel.backgroundColor = Theme.background.withAlphaComponent(0.55) }
        grid.onChoose = { slot, kind in MeleeCoreFighterTap(Int32(slot), Int32(kind)) }
    }

    func show(mode: Int, p1: Int, p2: Int, rows: [String]) {
        last = (mode, p1, p2, rows)
        redraw()
    }

    private func redraw() {
        let (mode, p1, p2, rows) = last
        onVisible(mode != 0)
        guard mode != 0 else {
            left.isHidden = true
            right.isHidden = true
            return
        }
        grid.removeFromSuperview()
        if mode == 3 {
            showLobbies(rows)
            return
        }
        grid.columns = landscape ? 4 : 9
        grid.pucks = mode == 1
            ? [SelectGrid.Puck(slot: 0, label: "1", colour: Self.p1, kind: p1),
               SelectGrid.Puck(slot: 1, label: "2", colour: Self.p2, kind: p2)]
            : [SelectGrid.Puck(slot: 0, label: "1", colour: Self.p1, kind: p1)]

        let cards: [UIView] = mode == 1
            ? [PlayerCard(player: "P1", kind: p1, colour: Self.p1, icon: portrait(p1)),
               PlayerCard(player: "P2", kind: p2, colour: Self.p2, icon: portrait(p2))]
            : [PlayerCard(player: "YOU", kind: p1, colour: Self.p1, icon: portrait(p1))]
        let buttons: [UIView] = mode == 1
            ? [action("Back", .back, Pad.b), action("Fight!", .fight, Pad.start)]
            : rows.enumerated().map { rowButton($1, row: $0 + 1) } + [action("Back", .back, Pad.b)]

        grid.removeFromSuperview()
        let cardRow = Self.row(cards, spacing: 8)
        if landscape {
            left.set(head: nil, items: [], fill: grid)
            if mode == 1 { cardRow.axis = .vertical }
            let side = UIStackView(arrangedSubviews: [cardRow, Self.column(buttons)])
            side.axis = .vertical
            side.spacing = 10
            cardRow.heightAnchor.constraint(equalToConstant: mode == 1 ? 210 : 104).isActive = true
            right.set(head: nil, items: [], fill: side)
            right.isHidden = false
        } else {
            let lower = mode == 1 ? Self.row(buttons, spacing: 10) : Self.column(buttons)
            // Spare height goes between the cards and the buttons, keeping the
            // tiles Melee-shaped and the buttons under the thumb.
            let spare = UIView()
            spare.setContentHuggingPriority(.defaultLow, for: .vertical)
            let stack = UIStackView(arrangedSubviews: [grid, cardRow, spare, lower])
            stack.axis = .vertical
            stack.spacing = 10
            // Melee's icons are 64x56.
            let gridHeight = grid.heightAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 3 * 56 / (9 * 64))
            gridHeight.priority = .required - 1
            gridHeight.isActive = true
            cardRow.heightAnchor.constraint(equalToConstant: 190).isActive = true
            for view in [grid, cardRow, lower] { view.setContentHuggingPriority(.required, for: .vertical) }
            left.set(head: nil, items: [], fill: stack)
            right.isHidden = true
        }
        left.isHidden = false
    }

    /// Same-named lobbies come as "Zelda (VRG5PD)": the code goes last.
    private static func joinTitle(_ name: String) -> String {
        if let match = name.wholeMatch(of: /(.*) \((\w+)\)/) {
            return "Join \(match.1)'s lobby (\(match.2))"
        }
        return "Join \(name)'s lobby"
    }

    // The open lobbies (mode 3) as buttons: a tap joins (menu row i, chosen
    // with A); with none open, one to create a lobby instead.
    private func showLobbies(_ names: [String]) {
        let title = UILabel()
        title.attributedText = NSAttributedString(string: names.isEmpty ? "No open lobbies" : "Open lobbies", attributes: [
            .font: Theme.font(17, .heavy), .foregroundColor: Theme.gold,
        ])
        let joins: [UIView] = names.enumerated().map { i, name in
            ActionButton(title: Self.joinTitle(name), style: .back, tall: true) {
                MeleeCoreMenuTap(Int32(i))
            }
        }
        let create = ActionButton(title: "Create a lobby", style: .fight, tall: true) {
            MeleeCoreMenuTap(Int32(MELEE_MENU_TAP_CREATE))
        }
        let back = action("Back", .back, Pad.b)
        if landscape {
            left.set(head: title, items: [], fill: Self.column(joins.isEmpty ? [UIView()] : joins))
            right.set(head: nil, items: [], fill: Self.column([create, back]))
            right.isHidden = false
        } else {
            let list = joins.isEmpty ? [create] : joins
            let spare = UIView()
            spare.setContentHuggingPriority(.defaultLow, for: .vertical)
            let stack = UIStackView(arrangedSubviews: [title] + list + [spare, back])
            stack.axis = .vertical
            stack.spacing = 10
            left.set(head: nil, items: [], fill: stack)
            right.isHidden = true
        }
        left.isHidden = false
    }

    static let p1 = UIColor(hex: 0xd8433f)
    static let p2 = UIColor(hex: 0x3a6ad8)

    private static func row(_ views: [UIView], spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .horizontal
        stack.spacing = spacing
        stack.distribution = .fillEqually
        return stack
    }

    private static func column(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = 10
        stack.distribution = .fillEqually
        return stack
    }

    // A menu row as a button: that row chosen with A.
    private func rowButton(_ label: String, row: Int) -> UIView {
        let fight = label.range(of: "share|ready|create", options: [.regularExpression, .caseInsensitive]) != nil
        // The game's rows are in capitals; buttons read better in sentence case.
        let text = label == label.uppercased() ? label.prefix(1) + label.dropFirst().lowercased() : label
        return ActionButton(title: String(text), style: fight ? .fight : .back, tall: true) {
            Haptics.press()
            MeleeCoreMenuTap(Int32(row))
        }
    }

    // A tap on Back or Fight is a press of B or START on the pad.
    private func action(_ title: String, _ style: RaisedButton.Style, _ bits: UInt16) -> UIView {
        ActionButton(title: title, style: style, tall: false) {
            Haptics.press()
            MeleeCoreSetPad(bits)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { MeleeCoreSetPad(0) }
        }
    }
}

final class ActionButton: RaisedButton {
    private let label = UILabel()
    private let action: () -> Void

    init(title: String, style: Style, tall: Bool, action: @escaping () -> Void) {
        self.action = action
        super.init(style: style)
        label.text = title
        label.textAlignment = .center
        label.numberOfLines = 2
        label.textColor = style == .fight ? Theme.goldInk : UIColor(hex: 0xcccccc)
        label.font = Theme.font(tall ? 16 : 18)
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: tall ? 40 : 44),
            heightAnchor.constraint(lessThanOrEqualToConstant: tall ? 64 : 52),
        ])
        setContentHuggingPriority(.required, for: .vertical)
        // A click, not a touch-down: the share sheet wants a finished tap.
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { action() }
}

// A player's card under the grid, as along the bottom of Melee's screen: the
// player's colour, their fighter large and its name.
final class PlayerCard: UIView {
    private let wash = CAGradientLayer()

    init(player: String, kind: Int, colour: UIColor, icon: UIImage?) {
        super.init(frame: .zero)
        layer.cornerRadius = 10
        layer.borderWidth = 2
        layer.borderColor = colour.cgColor
        clipsToBounds = true
        wash.colors = [colour.withAlphaComponent(0.55).cgColor, UIColor(hex: 0x15151c, alpha: 0.9).cgColor]
        wash.startPoint = CGPoint(x: 0, y: 0)
        wash.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(wash)

        let tag = UILabel()
        tag.attributedText = NSAttributedString(string: player, attributes: [
            .font: Theme.font(13, .black), .foregroundColor: UIColor.white, .kern: 1,
        ])
        let name = UILabel()
        name.text = Roster.name(of: kind).uppercased()
        name.font = Theme.font(17, .heavy)
        name.textColor = .white
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.6
        let text = UIStackView(arrangedSubviews: [tag, name])
        text.axis = .vertical
        text.spacing = 2

        let image = UIImageView(image: kind < 0 ? nil : icon)
        image.layer.magnificationFilter = .nearest
        image.contentMode = .scaleAspectFit
        if kind < 0 {
            let mark = UILabel()
            mark.text = "?"
            mark.font = Theme.font(30, .black)
            mark.textColor = Theme.gold
            mark.textAlignment = .center
            mark.translatesAutoresizingMaskIntoConstraints = false
            image.addSubview(mark)
            mark.centerXAnchor.constraint(equalTo: image.centerXAnchor).isActive = true
            mark.centerYAnchor.constraint(equalTo: image.centerYAnchor).isActive = true
        }
        // A portrait is 136x188; a stock icon, square.
        let aspect = icon.map { $0.size.width / max($0.size.height, 1) } ?? 1
        image.widthAnchor.constraint(equalTo: image.heightAnchor, multiplier: aspect).isActive = true
        if let icon, icon.size.width > 32 { image.layer.magnificationFilter = .linear }

        let stack = UIStackView(arrangedSubviews: [image, text])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            image.heightAnchor.constraint(equalTo: stack.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        wash.frame = bounds
    }
}

// The grid of fighters with the players' pucks over it.
final class SelectGrid: UIView {
    struct Puck {
        let slot: Int
        let label: String
        let colour: UIColor
        var kind: Int
    }

    /// A puck was dropped on a fighter: (player slot, character kind, -1 random).
    var onChoose: (Int, Int) -> Void = { _, _ in }
    var columns = 9 { didSet { if columns != oldValue { setNeedsLayout() } } }
    /// Melee's grid icons where it has them, else the stock icon.
    func setArt(plates: [Int: UIImage], stock: [Int: UIImage]) {
        for tile in tiles { tile.setArt(plate: plates[tile.kind], stock: stock[tile.kind]) }
    }
    var pucks: [Puck] = [] {
        didSet {
            syncPuckViews()
            setNeedsLayout()
        }
    }

    // Melee's select screen, row by row; Sheik takes the Ice Climbers' place
    // beside Zelda (Melee Tactics cannot drive the pair) and Random ends it.
    private static let order = [22, 8, 7, 5, 12, 17, 1, 0, 25,
                                20, 2, 11, 4, 16, 18, 19, 6, 21,
                                24, 13, 15, 10, 3, 9, 23, -1]
    private static let gap: CGFloat = 4
    private var tiles: [SelectTile] = []
    private var puckViews: [PuckView] = []
    private var dragging: (view: PuckView, touch: UITouch, offset: CGPoint)?
    private var lastTouchedSlot = 0
    private var hovered: SelectTile? {
        didSet {
            if oldValue !== hovered {
                oldValue?.isHovered = false
                hovered?.isHovered = true
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        for kind in Self.order {
            let fighter = kind < 0 ? Roster.random : Roster.fighters.first { $0.kind == kind }!
            let tile = SelectTile(fighter: fighter)
            tiles.append(tile)
            addSubview(tile)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func syncPuckViews() {
        while puckViews.count > pucks.count { puckViews.removeLast().removeFromSuperview() }
        while puckViews.count < pucks.count {
            let view = PuckView()
            puckViews.append(view)
            addSubview(view)
        }
        for (view, puck) in zip(puckViews, pucks) { view.configure(puck) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let rows = CGFloat((tiles.count + columns - 1) / columns)
        let width = (bounds.width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        let height = (bounds.height - Self.gap * (rows - 1)) / rows
        for (i, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: CGFloat(i % columns) * (width + Self.gap), y: CGFloat(i / columns) * (height + Self.gap),
                                width: width, height: height)
        }
        let diameter = min(max(min(width, height) * 0.62, 26), 36)
        for (index, view) in puckViews.enumerated() {
            view.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            view.layer.cornerRadius = diameter / 2
            if dragging?.view === view { continue }
            view.center = restingPoint(for: pucks[index], index: index, diameter: diameter)
        }
    }

    // On its fighter's lower corner, P1 left and P2 right, as Melee's coins sit.
    private func restingPoint(for puck: Puck, index: Int, diameter: CGFloat) -> CGPoint {
        guard let tile = tiles.first(where: { $0.kind == puck.kind }) else { return .zero }
        let x = index == 0 ? tile.frame.minX + diameter * 0.45 : tile.frame.maxX - diameter * 0.45
        return CGPoint(x: x, y: tile.frame.maxY - diameter * 0.4)
    }

    private func tile(at point: CGPoint) -> SelectTile? {
        tiles.first { $0.frame.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2).contains(point) }
    }

    private func choose(_ slot: Int, _ tile: SelectTile) {
        guard let index = pucks.firstIndex(where: { $0.slot == slot }) else { return }
        Haptics.pick()
        pucks[index].kind = tile.kind
        onChoose(slot, tile.kind)
    }

    private func settle() {
        UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.puckViews.forEach { $0.transform = .identity }
            self.layoutSubviews()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        // A puck under the finger (the top one first) is picked up.
        if let view = puckViews.reversed().first(where: { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }) {
            dragging = (view, touch, CGPoint(x: view.center.x - point.x, y: view.center.y - point.y))
            bringSubviewToFront(view)
            Haptics.press()
            UIView.animate(withDuration: 0.08) { view.transform = CGAffineTransform(scaleX: 1.25, y: 1.25) }
            if let index = puckViews.firstIndex(of: view) { lastTouchedSlot = pucks[index].slot }
            return
        }
        hovered = tile(at: point)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        if let (view, held, offset) = dragging, held === touch {
            view.center = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            hovered = tile(at: view.center)
        } else {
            hovered = tile(at: point)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        if let (view, held, _) = dragging, held === touch {
            dragging = nil
            if let target = tile(at: view.center), let index = puckViews.firstIndex(of: view) {
                choose(pucks[index].slot, target)
            }
            settle()
        } else if let target = tile(at: touch.location(in: self)) {
            // A tap moves the puck touched last (P1 to start with).
            choose(lastTouchedSlot, target)
            ripple(in: target, at: CGPoint(x: target.bounds.midX, y: target.bounds.midY))
            settle()
        }
        hovered = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dragging = nil
        hovered = nil
        settle()
    }
}

// A fighter's tile: Melee's own icon with its name plate, or for a fighter
// that has none (Sheik) the stock icon on a dark face with the name below,
// gold-edged while a puck hovers over it.
final class SelectTile: UIView {
    let kind: Int
    var isHovered = false {
        didSet { layer.borderColor = (isHovered ? Theme.gold : UIColor(hex: 0x3a3a4c)).cgColor }
    }

    private let image = UIImageView()
    private let stripe = CALayer()
    private let face = CAGradientLayer()
    private let mark = UILabel()
    private var plate = false

    init(fighter: Fighter) {
        kind = fighter.kind
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerRadius = 5
        layer.borderWidth = 1.5
        layer.borderColor = UIColor(hex: 0x3a3a4c).cgColor
        clipsToBounds = true
        face.colors = [UIColor(hex: 0x2c2c3c).cgColor, UIColor(hex: 0x16161e).cgColor]
        layer.addSublayer(face)
        stripe.backgroundColor = fighter.colour.cgColor
        layer.addSublayer(stripe)
        image.contentMode = .scaleAspectFit
        addSubview(image)
        mark.text = kind < 0 ? "?" : fighter.name.uppercased()
        mark.font = Theme.font(kind < 0 ? 22 : 8, .black)
        mark.textColor = kind < 0 ? Theme.gold : .white
        mark.textAlignment = .center
        mark.adjustsFontSizeToFitWidth = true
        mark.minimumScaleFactor = 0.5
        addSubview(mark)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setArt(plate: UIImage?, stock: UIImage?) {
        self.plate = plate != nil
        image.image = plate ?? stock
        image.layer.magnificationFilter = plate != nil ? .linear : .nearest
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.frame = bounds
        mark.isHidden = plate
        stripe.isHidden = plate
        if plate {
            image.contentMode = .scaleToFill
            image.frame = bounds
            return
        }
        stripe.frame = CGRect(x: 0, y: bounds.height - 3, width: bounds.width, height: 3)
        if kind < 0 {
            image.frame = .zero
            mark.frame = bounds
            return
        }
        // The stock icon above the name.
        let nameHeight = bounds.height * 0.28
        let side = min(bounds.width, bounds.height - nameHeight - 3) * 0.9
        image.contentMode = .scaleAspectFit
        image.frame = CGRect(x: (bounds.width - side) / 2, y: 2, width: side, height: side)
        mark.frame = CGRect(x: 2, y: bounds.height - nameHeight - 3, width: bounds.width - 4, height: nameHeight)
        mark.font = Theme.font(nameHeight * 0.75, .black)
    }
}

// A player's puck: a coin in their colour with their number.
final class PuckView: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.borderWidth = 2.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.6
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)
        label.textAlignment = .center
        label.textColor = .white
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ puck: SelectGrid.Puck) {
        backgroundColor = puck.colour
        label.text = puck.label
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        label.font = Theme.font(bounds.height * 0.5, .black)
    }
}
