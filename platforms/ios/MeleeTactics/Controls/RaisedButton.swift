// SPDX-License-Identifier: GPL-3.0-or-later
// The raised button the page's picks, tiles and menu rows share: a face on a
// dark lip that a press sinks onto, an optional colour stripe down its left
// side, and gold once it is chosen.
import UIKit

class RaisedButton: UIControl {
    enum Style {
        case row // a pick: dark face, lip below
        case tile // a fighter tile: flat, outlined in gold when chosen
        case fight // a gold action (Fight!, Ready, Share)
        case back // a quiet action (Back)
    }

    var style: Style { didSet { paint() } }
    var tint: UIColor = UIColor(hex: 0x8a8aa0) { didSet { paint() } }
    var isCurrent = false { didSet { paint() } }
    var isChosen = false { didSet { paint() } }
    /// A pick's own colour (a move tile: its GameCube button) in place of the
    /// dark face; chosen, it keeps it and is ringed in gold.
    var faceColour: UIColor? { didSet { paint() } }
    /// Fires on touch-down, as the page's pointerdown: a pick counts at once.
    var onPress: (() -> Void)?

    private let face = CAGradientLayer()
    private let stripe = CALayer()
    private let outline = CALayer()
    var lipHeight: CGFloat { style == .tile ? 0 : style == .row ? 4 : 3 }

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        layer.addSublayer(face)
        face.addSublayer(stripe)
        face.addSublayer(outline)
        face.masksToBounds = true
        layer.shadowOpacity = 1
        layer.shadowRadius = 0
        addTarget(self, action: #selector(down(_:event:)), for: .touchDown)
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.frame = bounds
        face.cornerRadius = style == .tile ? 7 : 10
        stripe.frame = CGRect(x: 0, y: 0, width: style == .tile ? 5 : 6, height: bounds.height)
        outline.frame = bounds
        outline.cornerRadius = face.cornerRadius
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: face.cornerRadius).cgPath
        CATransaction.commit()
    }

    override var isHighlighted: Bool { didSet { paint() } }

    func paint() {
        let pressed = isHighlighted || (style == .row && isChosen)
        let gold = [Theme.goldTop.cgColor, Theme.goldBottom.cgColor]
        switch style {
        case .row:
            if let faceColour {
                face.colors = [faceColour.lighter(0.12).cgColor, faceColour.cgColor]
                layer.shadowColor = faceColour.lighter(-0.4).cgColor
                outline.borderWidth = isChosen ? 3 : isCurrent ? 2 : 0
                outline.borderColor = UIColor(hex: 0xe0b030, alpha: isChosen ? 1 : 0.8).cgColor
                break
            }
            face.colors = isChosen ? gold : [Theme.rowTop.cgColor, Theme.rowBottom.cgColor]
            layer.shadowColor = Theme.rowLip.cgColor
            outline.borderWidth = isCurrent && !isChosen ? 2 : 0
            outline.borderColor = UIColor(hex: 0xe0b030, alpha: 0.55).cgColor
        case .tile:
            let colour = isChosen ? Theme.tileChosen : Theme.tile
            face.colors = [colour.cgColor, colour.cgColor]
            layer.shadowColor = UIColor.clear.cgColor
            outline.borderWidth = isChosen ? 2 : 0
            outline.borderColor = UIColor(hex: 0xe0b030).cgColor
        case .fight:
            face.colors = gold
            layer.shadowColor = Theme.goldLip.cgColor
            outline.borderWidth = 0
        case .back:
            face.colors = [Theme.back.cgColor, Theme.back.cgColor]
            layer.shadowColor = Theme.backLip.cgColor
            outline.borderWidth = 0
        }
        stripe.isHidden = !(style == .row || style == .tile)
        stripe.backgroundColor = tint.cgColor
        layer.shadowOffset = CGSize(width: 0, height: pressed ? 0 : lipHeight)
        let sink: CGAffineTransform = style == .tile
            ? (isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity)
            : CGAffineTransform(translationX: 0, y: pressed ? lipHeight : 0)
        UIView.animate(withDuration: 0.06, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.transform = sink
        }
    }

    @objc private func down(_ sender: RaisedButton, event: UIEvent) {
        if let touch = event.allTouches?.first { ripple(in: self, at: touch.location(in: self)) }
        onPress?()
    }
}

extension UIColor {
    /// Towards white by [amount] (0...1), or towards black when negative.
    func lighter(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let to: CGFloat = amount >= 0 ? 1 : 0
        let t = abs(amount)
        return UIColor(red: r + (to - r) * t, green: g + (to - g) * t, blue: b + (to - b) * t, alpha: a)
    }
}
