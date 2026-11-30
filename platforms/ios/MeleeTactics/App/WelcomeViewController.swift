// SPDX-License-Identifier: GPL-3.0-or-later
// The first launch: the only thing to choose is the disc (the page's
// #welcome). Every other menu is in the game itself.
import UIKit
import UniformTypeIdentifiers

final class WelcomeViewController: UIViewController, UIDocumentPickerDelegate {
    var invited = false
    var onDisc: (URL) -> Void = { _ in }

    private let button = ActionButton(title: "Choose your Melee ISO", style: .fight, tall: false) {}
    private let status = UILabel()
    private let bar = UIProgressView(progressViewStyle: .default)

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background

        let title = UILabel()
        title.attributedText = NSAttributedString(string: "MELEE TACTICS", attributes: [
            .font: Theme.font(28, .bold), .foregroundColor: Theme.text, .kern: 1.7,
        ])
        let invite = paragraph("You're invited to a match! Choose your Melee disc and you'll go straight into your friend's lobby.",
                               colour: UIColor(hex: 0xf0c850), size: 16, weight: .semibold)
        invite.isHidden = !invited
        let note = paragraph("Super Smash Bros. Melee, NTSC 1.02 (GALE01). It stays on this device, and the app remembers it "
                             + "for next time. You can also drop it into the app's folder in Files or Finder.",
                             colour: Theme.dim, size: 13, weight: .regular)
        status.textColor = UIColor(hex: 0xffcc66)
        status.font = Theme.font(14, .regular)
        status.numberOfLines = 0
        status.textAlignment = .center
        bar.progressTintColor = Theme.goldBottom
        bar.isHidden = true

        let buttonHolder = UIView()
        button.translatesAutoresizingMaskIntoConstraints = false
        buttonHolder.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: buttonHolder.centerXAnchor),
            button.topAnchor.constraint(equalTo: buttonHolder.topAnchor),
            button.bottomAnchor.constraint(equalTo: buttonHolder.bottomAnchor),
            button.widthAnchor.constraint(equalToConstant: 280),
            button.heightAnchor.constraint(equalToConstant: 52),
        ])
        button.addTarget(self, action: #selector(choose), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, invite, buttonHolder, bar, status, note])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 18
        stack.setCustomSpacing(26, after: title)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        title.textAlignment = .center
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
        ])
    }

    private func paragraph(_ text: String, colour: UIColor, size: CGFloat, weight: UIFont.Weight) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = colour
        label.font = Theme.font(size, weight)
        label.numberOfLines = 0
        label.textAlignment = .center
        return label
    }

    func show(status text: String) { status.text = text }

    @objc private func choose() {
        let types = DiscStore.extensions.compactMap { UTType(filenameExtension: $0) } + [.data]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        button.isEnabled = false
        button.alpha = 0.5
        bar.isHidden = false
        bar.progress = 0
        show(status: "Copying the disc…")
        DiscStore.remember(url, progress: { [weak self] fraction in
            self?.bar.progress = Float(fraction)
        }, done: { [weak self] result in
            guard let self else { return }
            self.bar.isHidden = true
            self.button.isEnabled = true
            self.button.alpha = 1
            switch result {
            case .success(let disc):
                self.show(status: "Starting…")
                self.onDisc(disc)
            case .failure(let error):
                self.show(status: error.localizedDescription)
            }
        })
    }
}
