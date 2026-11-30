// SPDX-License-Identifier: GPL-3.0-or-later
// What the game is waiting on, shown plainly: a pill with a spinner, a tick or
// a warning for the menus' status (pc_menu_status), and a full-screen overlay
// while the game starts. The twins of the Android app's StatusViews.kt and the
// page's status pill.
import UIKit

/// PC_STATUS_* in src/pc/plan_ui.h.
enum StatusTone: Int {
    case none = 0, info, busy, good, error
}

final class StatusPill: UIView {
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let mark = UILabel()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Theme.background.withAlphaComponent(0.88)
        layer.borderWidth = 1.5
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 8
        spinner.color = Theme.gold
        mark.font = Theme.font(15, .heavy)
        label.font = Theme.font(15, .semibold)
        label.textColor = Theme.text
        label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [spinner, mark, label])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
        alpha = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    /// The width that fits the text on one line, with the spinner or mark.
    var preferredWidth: CGFloat {
        let text = (label.text ?? "") as NSString
        let width = text.size(withAttributes: [.font: label.font as Any]).width
        let icon: CGFloat = spinner.isHidden && mark.isHidden ? 0 : 28
        return ceil(width) + icon + 32
    }

    func show(_ text: String, tone: StatusTone) {
        let visible = tone != .none && !text.isEmpty
        if visible {
            label.text = text
            let colour: UIColor
            switch tone {
            case .busy: colour = Theme.gold
            case .good: colour = UIColor(hex: 0x40c070)
            case .error: colour = UIColor(hex: 0xe0503a)
            default: colour = Theme.dim
            }
            layer.borderColor = colour.withAlphaComponent(0.8).cgColor
            mark.textColor = colour
            mark.text = tone == .good ? "✓" : tone == .error ? "!" : nil
            mark.isHidden = tone == .busy || tone == .info
            if tone == .busy { spinner.startAnimating() } else { spinner.stopAnimating() }
            spinner.isHidden = tone != .busy
            if tone != .busy { Haptics.press() }
        }
        superview?.setNeedsLayout()
        UIView.animate(withDuration: 0.2) { self.alpha = visible ? 1 : 0 }
    }
}

/// While the game starts: its first frames compile graphics, which on a warm
/// phone can take a while, so this says so instead of a still screen.
final class StartupOverlay: UIView {
    private let spinner = UIActivityIndicatorView(style: .large)
    private let label = UILabel()
    private let detail = UILabel()
    private var started = Date()
    private var timer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background
        spinner.color = Theme.gold
        spinner.startAnimating()
        label.text = "Starting Melee Tactics…"
        label.font = Theme.font(18, .bold)
        label.textColor = Theme.text
        detail.font = Theme.font(13, .regular)
        detail.textColor = Theme.dim
        detail.numberOfLines = 0
        detail.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, label, detail])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func tick() {
        let seconds = Int(Date().timeIntervalSince(started))
        if seconds >= 6 {
            detail.text = "Preparing graphics (\(seconds)s). The first start, or a warm phone, can take a little longer."
        }
    }

    func finish() {
        timer?.invalidate()
        UIView.animate(withDuration: 0.25, animations: { self.alpha = 0 }) { _ in self.removeFromSuperview() }
    }
}
