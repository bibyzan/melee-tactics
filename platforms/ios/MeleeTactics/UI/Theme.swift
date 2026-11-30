// SPDX-License-Identifier: GPL-3.0-or-later
// The look the browser page uses (platforms/browser/index.html), so the app
// and the page read as the same game: a near-black field, gold for what is
// chosen, raised buttons on a dark lip.
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}

enum Theme {
    static let background = UIColor(hex: 0x0b0b10)
    static let text = UIColor(hex: 0xe8e8f0)
    static let dim = UIColor(hex: 0x9a9ab0)
    static let gold = UIColor(hex: 0xf0c850)
    static let goldTop = UIColor(hex: 0xffd866)
    static let goldBottom = UIColor(hex: 0xe0a820)
    static let goldLip = UIColor(hex: 0x8a6410)
    static let goldInk = UIColor(hex: 0x1a1406)
    static let rowTop = UIColor(hex: 0x34344a)
    static let rowBottom = UIColor(hex: 0x26263a)
    static let rowLip = UIColor(hex: 0x14141c)
    static let tile = UIColor(hex: 0x22222e)
    static let tileChosen = UIColor(hex: 0x3a3220)
    static let back = UIColor(hex: 0x2c2c3a)
    static let backLip = UIColor(hex: 0x1a1a22)

    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .heavy) -> UIFont {
        .systemFont(ofSize: size, weight: weight)
    }
}

// A ring that spreads from where the thumb landed, so a press is felt even
// under the thumb (touch.mjs ripple).
func ripple(in view: UIView, at point: CGPoint) {
    let ring = CAShapeLayer()
    ring.path = UIBezierPath(ovalIn: CGRect(x: -10, y: -10, width: 20, height: 20)).cgPath
    ring.fillColor = UIColor(white: 1, alpha: 0.4).cgColor
    ring.position = point
    view.layer.addSublayer(ring)
    let grow = CABasicAnimation(keyPath: "transform.scale")
    grow.fromValue = 0.3
    grow.toValue = 9
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0
    let group = CAAnimationGroup()
    group.animations = [grow, fade]
    group.duration = 0.38
    group.timingFunction = CAMediaTimingFunction(name: .easeOut)
    group.isRemovedOnCompletion = false
    group.fillMode = .forwards
    CATransaction.begin()
    CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
    ring.add(group, forKey: "ripple")
    CATransaction.commit()
}

// A short tap of the Taptic Engine for a press (the page's navigator.vibrate).
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)

    static func press() { light.impactOccurred(intensity: 0.7) }
    static func pick() { rigid.impactOccurred() }
}
