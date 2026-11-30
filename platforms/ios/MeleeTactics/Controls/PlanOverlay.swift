// SPDX-License-Identifier: GPL-3.0-or-later
// The pick list as big buttons (melee_host.c mirrors it here), over the
// on-screen controls while a break waits for this player: below the game in
// portrait, in a bar across the bottom of the fight in landscape. A tap picks and locks in that move; while the other player is
// choosing it shows that instead. The twin of touch.mjs createPlanOverlay.
import MeleeCore
import UIKit

final class PlanOverlay {
    let left = PanelView()
    let right = PanelView()
    private var last: (title: String, sub: String, labels: [String], icons: [String], cursor: Int)?
    /// The picks as move icons, when every one has them (MoveIcons.swift).
    private let flow = TileFlow()
    var landscape = true { didSet { if landscape != oldValue { redraw() } } }
    /// Over the fight in portrait too (it extends under the picks there).
    var overGame = false { didSet { if overGame != oldValue { redraw() } } }
    /// The panel came up, went away or changed size.
    var onChange: () -> Void = {}
    /// Up to this many picks a row in the landscape bar.
    private static let perRow = 5

    init() {
        left.isHidden = true
        right.isHidden = true
    }

    var isShowing: Bool { last != nil }

    func show(title: String, sub: String, labels: [String], icons: [String], cursor: Int) {
        last = (Self.withoutPercent(title), Self.withoutPercent(sub), labels, icons, cursor)
        redraw()
    }

    /// Every pick has its icons: the panel shows tiles rather than names.
    private var iconMode: Bool {
        guard let last, !last.labels.isEmpty, last.icons.count == last.labels.count else { return false }
        return last.icons.allSatisfy { !$0.isEmpty }
    }

    /// The game's HUD shows the percentages, so the header leaves them out:
    /// "P1 Fox  0%" reads "P1 Fox".
    private static func withoutPercent(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*\d+%"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    func hide() {
        last = nil
        redraw()
    }

    /// The landscape bar's height for the picks now up: one or two rows of
    /// buttons (or the header line alone), above the home indicator.
    func barHeight(width: CGFloat, safe: UIEdgeInsets) -> CGFloat {
        if iconMode {
            flow.tileHeight = Self.tileHeight(landscape: true)
            return 8 + flow.height(width: width - 16 - safe.left - safe.right) + max(safe.bottom, 8)
        }
        let count = last?.labels.count ?? 0
        let rows = count > Self.perRow ? 2 : 1
        let head: CGFloat = count == 0 ? 20 + 6 : 0 // only when there is nothing to pick
        return 8 + head + CGFloat(rows) * 54 + CGFloat(rows - 1) * 8 + max(safe.bottom, 8)
    }

    private func redraw() {
        defer { onChange() }
        guard let (title, sub, labels, icons, cursor) = last else {
            left.isHidden = true
            right.isHidden = true
            return
        }
        if iconMode {
            right.isHidden = true
            left.backgroundColor = Theme.background.withAlphaComponent(landscape ? 0.72 : (overGame ? 0.6 : 1))
            flow.tileHeight = Self.tileHeight(landscape: landscape)
            flow.tiles = zip(labels, icons).enumerated().map { tile($1.1, label: $1.0, index: $0, cursor: cursor) }
            left.set(head: nil, items: [], fill: flow)
            left.isHidden = false
            return
        }
        let rows = labels.enumerated().map { row($1, index: $0, cursor: cursor) }
        // The buttons speak for themselves; the line above them is only for
        // when there is nothing to pick ("The other player is choosing...").
        right.isHidden = true
        if landscape {
            // Over the fight: see-through, so the fighters stay in view.
            left.backgroundColor = Theme.background.withAlphaComponent(0.72)
            let perRow = rows.count > Self.perRow ? (rows.count + 1) / 2 : max(rows.count, 1)
            left.set(head: rows.isEmpty ? PanelView.head(title, strong: true, then: sub) : nil, items: rows,
                     columns: perRow)
        } else {
            left.backgroundColor = overGame ? Theme.background.withAlphaComponent(0.6) : Theme.background
            left.set(head: rows.isEmpty ? PanelView.head(title, strong: true, then: sub) : nil, items: rows)
        }
        left.isHidden = false
    }

    /// Smaller over the fight in landscape; roomier below it in portrait.
    private static func tileHeight(landscape: Bool) -> CGFloat {
        landscape ? 74 : 90
    }

    private func tile(_ icon: String, label: String, index: Int, cursor: Int) -> MoveTile {
        let tile = MoveTile(icon: icon, label: label)
        tile.isCurrent = index == cursor
        tile.onPress = { [weak self, weak tile] in
            Haptics.pick()
            self?.flow.tiles.forEach { $0.isCurrent = false }
            tile?.isCurrent = true
            tile?.isChosen = true
            MeleeCorePlanTap(Int32(index))
        }
        return tile
    }

    private func row(_ label: String, index: Int, cursor: Int) -> UIView {
        let (intent, move, tint) = Roster.split(label: label)
        let button = PlanRow(intent: intent, move: move, tint: tint)
        button.isCurrent = index == cursor
        button.onPress = { [weak self, weak button] in
            Haptics.pick()
            for case let other as PlanRow in (self?.left.items ?? []) + (self?.right.items ?? []) {
                other.isCurrent = false
            }
            button?.isCurrent = true
            button?.isChosen = true
            MeleeCorePlanTap(Int32(index))
        }
        return button
    }
}

final class PlanRow: RaisedButton {
    private let small = UILabel()
    private let text = UILabel()

    init(intent: String?, move: String, tint: UIColor) {
        super.init(style: .row)
        self.tint = tint
        small.text = intent?.uppercased()
        small.isHidden = intent == nil
        text.text = move
        text.numberOfLines = 2
        text.lineBreakMode = .byTruncatingTail
        let stack = UIStackView(arrangedSubviews: [small, text])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            heightAnchor.constraint(lessThanOrEqualToConstant: 72),
        ])
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The page sizes its text from the band: clamp(12px, ..., 20px).
        let size = min(max(bounds.height * 0.3, 12), 19)
        text.font = Theme.font(size, .bold)
        small.font = Theme.font(size * 0.62, .heavy)
    }

    override func paint() {
        super.paint()
        small.textColor = isChosen ? UIColor(hex: 0x5a4208) : tint
        text.textColor = isChosen ? Theme.goldInk : Theme.text
        small.attributedText = small.text.map { NSAttributedString(string: $0, attributes: [.kern: 1.0]) }
    }
}

// A column of a header and buttons on the page's dark field: one side band in
// landscape, the space below the game in portrait.
final class PanelView: UIView {
    private(set) var items: [UIView] = []
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background
        stack.axis = .vertical
        stack.spacing = 8
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
        ])
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        insetsLayoutMarginsFromSafeArea = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Rows share the space below the header equally, as the page's flex: 1.
    func set(head: UIView?, items: [UIView], fill: UIView? = nil, columns: Int = 1) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        self.items = items
        if let head {
            head.setContentHuggingPriority(.required, for: .vertical)
            stack.addArrangedSubview(head)
        }
        if let fill {
            stack.addArrangedSubview(fill)
        }
        // In columns, a row at a time; a short last row keeps the same widths.
        let lines: [UIView] = columns <= 1 ? items : stride(from: 0, to: items.count, by: columns).map { start in
            let cells = Array(items[start..<min(start + columns, items.count)])
            let spacers = (0..<(columns - cells.count)).map { _ in UIView() }
            let line = UIStackView(arrangedSubviews: cells + spacers)
            line.axis = .horizontal
            line.spacing = 8
            line.distribution = .fillEqually
            return line
        }
        let rows = UIStackView(arrangedSubviews: lines)
        rows.axis = .vertical
        rows.spacing = 8
        rows.distribution = .fillEqually
        if !items.isEmpty { stack.addArrangedSubview(rows) }
    }

    static func head(_ text: String, strong: Bool, then rest: String? = nil) -> UILabel {
        let label = UILabel()
        let size: CGFloat = 14
        let line = NSMutableAttributedString(string: text, attributes: [
            .font: Theme.font(size, strong ? .bold : .regular),
            .foregroundColor: strong ? Theme.gold : UIColor(hex: 0xdddddd),
        ])
        if let rest, !rest.isEmpty {
            line.append(NSAttributedString(string: "  " + rest, attributes: [
                .font: Theme.font(size, .regular), .foregroundColor: UIColor(hex: 0xdddddd),
            ]))
        }
        label.attributedText = line
        label.numberOfLines = 2
        return label
    }
}
