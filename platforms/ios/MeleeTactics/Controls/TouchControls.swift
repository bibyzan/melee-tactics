// SPDX-License-Identifier: GPL-3.0-or-later
// On-screen controls in the space around the game: beside it in landscape,
// below it in portrait. They drive GameCube controller 1 through the game's
// virtual pad (MeleeCoreSetPad), which is all Melee Tactics needs: a D-pad
// for the menus and picks, A, B and Start. The twin of touch.mjs
// createTouchControls.
import MeleeCore
import UIKit

// GameCube controller bits (melee_host.h MELEE_PAD_*).
enum Pad {
    static let left = UInt16(MELEE_PAD_LEFT)
    static let right = UInt16(MELEE_PAD_RIGHT)
    static let down = UInt16(MELEE_PAD_DOWN)
    static let up = UInt16(MELEE_PAD_UP)
    static let a = UInt16(MELEE_PAD_A)
    static let b = UInt16(MELEE_PAD_B)
    static let start = UInt16(MELEE_PAD_START)
}

final class TouchControls {
    let dpad = DPadView()
    let face = FaceButtonsView()
    private var last: UInt16 = 0xffff

    init() {
        dpad.onChange = { [weak self] in self?.update() }
        face.onChange = { [weak self] in self?.update() }
    }

    private func update() {
        let mask = dpad.direction | face.held
        guard mask != last else { return }
        if mask & ~last != 0 { Haptics.press() }
        last = mask
        MeleeCoreSetPad(mask)
    }
}

// A cross on a round base, as on the GameCube pad. It reads the direction
// from where the thumb is, so sliding round it changes direction without
// lifting; the arm under the thumb lights and the cross tilts toward it.
final class DPadView: UIView {
    private(set) var direction: UInt16 = 0
    var onChange: () -> Void = {}

    private let base = CAGradientLayer()
    private let hub = CALayer()
    private var arms: [UInt16: (layer: CAGradientLayer, label: UILabel)] = [:]
    private var touch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        clipsToBounds = true
        base.type = .radial
        base.colors = [UIColor(hex: 0x262634).cgColor, UIColor(hex: 0x15151c).cgColor]
        base.startPoint = CGPoint(x: 0.5, y: 0.4)
        base.endPoint = CGPoint(x: 1.2, y: 1.1)
        base.borderColor = UIColor(hex: 0x2a2a38).cgColor
        base.borderWidth = 2
        layer.addSublayer(base)
        hub.backgroundColor = UIColor(hex: 0x3a3a4c).cgColor
        layer.addSublayer(hub)
        for (bit, glyph) in [(Pad.up, "▲"), (Pad.left, "◀"),
                             (Pad.right, "▶"), (Pad.down, "▼")] {
            let arm = CAGradientLayer()
            arm.cornerRadius = 12
            arm.shadowColor = UIColor(hex: 0x1c1c26).cgColor
            arm.shadowOpacity = 1
            arm.shadowRadius = 0
            arm.shadowOffset = CGSize(width: 0, height: 3)
            layer.addSublayer(arm)
            let label = UILabel()
            label.text = glyph
            label.textAlignment = .center
            addSubview(label)
            arms[bit] = (arm, label)
        }
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = bounds.width
        base.frame = bounds
        base.cornerRadius = s / 2
        hub.frame = CGRect(x: s * 0.33, y: s * 0.33, width: s * 0.34, height: s * 0.34)
        let frames: [UInt16: (CGRect, CACornerMask)] = [
            Pad.up: (CGRect(x: s * 0.33, y: s * 0.01, width: s * 0.34, height: s * 0.33),
                                   [.layerMinXMinYCorner, .layerMaxXMinYCorner]),
            Pad.down: (CGRect(x: s * 0.33, y: s * 0.66, width: s * 0.34, height: s * 0.33),
                                     [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]),
            Pad.left: (CGRect(x: s * 0.01, y: s * 0.33, width: s * 0.33, height: s * 0.34),
                                     [.layerMinXMinYCorner, .layerMinXMaxYCorner]),
            Pad.right: (CGRect(x: s * 0.66, y: s * 0.33, width: s * 0.33, height: s * 0.34),
                                      [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]),
        ]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (bit, (frame, corners)) in frames {
            arms[bit]?.layer.frame = frame
            arms[bit]?.layer.maskedCorners = corners
            arms[bit]?.label.frame = frame
            arms[bit]?.label.font = .systemFont(ofSize: s * 0.09)
        }
        CATransaction.commit()
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.06)
        for (bit, arm) in arms {
            let lit = bit == direction
            arm.layer.colors = lit ? [Theme.goldTop.cgColor, Theme.goldBottom.cgColor]
                                   : [UIColor(hex: 0x44445a).cgColor, UIColor(hex: 0x34344a).cgColor]
            arm.layer.shadowColor = (lit ? UIColor(hex: 0xe0b030, alpha: 0.6) : UIColor(hex: 0x1c1c26)).cgColor
            arm.layer.shadowRadius = lit ? 7 : 0
            arm.layer.shadowOffset = lit ? .zero : CGSize(width: 0, height: 3)
            arm.label.textColor = lit ? Theme.goldInk : UIColor(hex: 0x9a9ab4)
        }
        CATransaction.commit()
        var tilt = CATransform3DIdentity
        tilt.m34 = -1 / 500
        let angle = 9 * CGFloat.pi / 180
        switch direction {
        case Pad.up: tilt = CATransform3DRotate(tilt, angle, 1, 0, 0)
        case Pad.down: tilt = CATransform3DRotate(tilt, -angle, 1, 0, 0)
        case Pad.left: tilt = CATransform3DRotate(tilt, -angle, 0, 1, 0)
        case Pad.right: tilt = CATransform3DRotate(tilt, angle, 0, 1, 0)
        default: break
        }
        UIView.animate(withDuration: 0.08, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.transform3D = tilt
        }
    }

    private func aim(_ point: CGPoint) {
        let x = point.x - bounds.midX, y = point.y - bounds.midY
        let new: UInt16
        if hypot(x, y) < bounds.width * 0.12 {
            new = 0
        } else if abs(x) > abs(y) {
            new = x < 0 ? Pad.left : Pad.right
        } else {
            new = y < 0 ? Pad.up : Pad.down
        }
        guard new != direction else { return }
        direction = new
        paint()
        onChange()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let first = touches.first else { return }
        touch = first
        let point = first.location(in: self)
        aim(point)
        ripple(in: self, at: point)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch, touches.contains(touch) { aim(touch.location(in: self)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }

    private func release(_ touches: Set<UITouch>) {
        guard let touch, touches.contains(touch) else { return }
        self.touch = nil
        direction = 0
        paint()
        onChange()
    }
}

// A, B and START: domed, with a lip underneath; pressing sinks them onto it.
final class FaceButtonsView: UIView {
    var onChange: () -> Void = {}
    var held: UInt16 { buttons.reduce(0) { $1.isDown ? $0 | $1.bit : $0 } }

    private lazy var buttons: [PadButton] = [
        PadButton(bit: Pad.start, title: "START", colour: UIColor(hex: 0xb9b9c8),
                  lip: UIColor(hex: 0x6c6c7c), ink: UIColor(hex: 0x22222c), pill: true),
        PadButton(bit: Pad.b, title: "B", colour: UIColor(hex: 0xd8433f),
                  lip: UIColor(hex: 0x862422), ink: .white, pill: false),
        PadButton(bit: Pad.a, title: "A", colour: UIColor(hex: 0x2fb86a),
                  lip: UIColor(hex: 0x1b7040), ink: .white, pill: false),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        for button in buttons {
            button.onChange = { [weak self] in self?.onChange() }
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = bounds.width
        // Placed as the page's .btn-a / .btn-b / .btn-start.
        buttons[0].frame = CGRect(x: s * 0.32, y: s * 0.06, width: s * 0.36, height: s * 0.15)
        buttons[1].frame = CGRect(x: s * 0.06, y: s * (1 - 0.04 - 0.28), width: s * 0.28, height: s * 0.28)
        buttons[2].frame = CGRect(x: s * (1 - 0.08 - 0.46), y: s * (1 - 0.14 - 0.46), width: s * 0.46, height: s * 0.46)
        for button in buttons { button.fontSize = s * (button.bit == Pad.start ? 0.06 : 0.1) }
    }
}

final class PadButton: UIView {
    let bit: UInt16
    var onChange: () -> Void = {}
    var fontSize: CGFloat = 16 { didSet { label.font = Theme.font(fontSize) } }
    private(set) var isDown = false

    private let dome = CAGradientLayer()
    private let shine = CAGradientLayer()
    private let label = UILabel()
    private let lip: UIColor
    private var touches = Set<UITouch>()

    init(bit: UInt16, title: String, colour: UIColor, lip: UIColor, ink: UIColor, pill: Bool) {
        self.bit = bit
        self.lip = lip
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        dome.colors = [colour.cgColor, colour.cgColor]
        dome.shadowColor = lip.cgColor
        dome.shadowOpacity = 1
        dome.shadowRadius = 0
        layer.addSublayer(dome)
        shine.type = .radial
        shine.colors = [UIColor(white: 1, alpha: 0.33).cgColor, UIColor(white: 1, alpha: 0).cgColor]
        shine.startPoint = CGPoint(x: 0.35, y: 0.3)
        shine.endPoint = CGPoint(x: 0.8, y: 0.75)
        dome.addSublayer(shine)
        label.text = title
        label.textColor = ink
        label.textAlignment = .center
        if pill {
            label.attributedText = NSAttributedString(string: title, attributes: [.kern: 1.2])
        } else {
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.4
            label.layer.shadowRadius = 1
            label.layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dome.frame = bounds
        dome.cornerRadius = min(bounds.width, bounds.height) / 2
        shine.frame = dome.bounds
        shine.cornerRadius = dome.cornerRadius
        label.frame = bounds
        sink(isDown, animated: false)
        CATransaction.commit()
    }

    private func sink(_ down: Bool, animated: Bool) {
        let size = superview?.bounds.width ?? bounds.width * 2
        let apply = {
            self.dome.shadowOffset = CGSize(width: 0, height: size * (down ? 0.004 : 0.025))
            self.transform = down ? CGAffineTransform(translationX: 0, y: size * 0.022).scaledBy(x: 0.97, y: 0.97) : .identity
            self.alpha = 1
            self.dome.opacity = down ? 0.92 : 1
        }
        if animated {
            UIView.animate(withDuration: 0.06, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: apply)
        } else {
            apply()
        }
    }

    // A press is any finger on the button; it lifts when the last one does.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasDown = isDown
        self.touches.formUnion(touches)
        isDown = true
        if let first = touches.first { ripple(in: self, at: first.location(in: self)) }
        if !wasDown {
            sink(true, animated: true)
            onChange()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        self.touches.subtract(touches)
        guard self.touches.isEmpty, isDown else { return }
        isDown = false
        sink(false, animated: true)
        onChange()
    }
}
