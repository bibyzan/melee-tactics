// SPDX-License-Identifier: GPL-3.0-or-later
// The screen while playing: SDL's game view and the controls, the pick
// buttons and the fighter grid around or over it.
//
// Landscape: the game fills the screen, fights drawn widescreen to its
// aspect (melee_host.c); the D-pad and buttons sit over its bottom corners, the
// picks run across the bottom over the fight, and the fighter grid takes the
// bands either side of the 4:3 menus.
// Portrait: as the page lays out #stage (index.html), the game at full width
// and 4:3, the controls and picks in the space below, split in two; during a
// fight the game view extends down under the picks.
//
// SDL's own view controller is kept as a child, its view given exactly the
// game's rectangle; SDL reports that as the window size and the game's frame
// is fitted to it.
import GameController
import MeleeCore
import UIKit

final class GameViewController: UIViewController {
    let game: UIViewController
    let controls = TouchControls()
    let plan = PlanOverlay()
    let picker = FighterPicker()
    let statusPill = StatusPill()
    private var startup: StartupOverlay? = StartupOverlay()
    private var statusTop: CGFloat = 0

    private let padLeft = PassThroughView()
    private let padRight = PassThroughView()

    init(game: UIViewController) {
        self.game = game
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    // A thumb on the D-pad near the edge must not pull the home indicator or
    // Control Center first.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        addChild(game)
        view.addSubview(game.view)
        game.didMove(toParent: self)
        game.view.autoresizingMask = []
        for pad in [padLeft, padRight] {
            pad.backgroundColor = .clear
            view.addSubview(pad)
        }
        plan.onChange = { [weak self] in self?.view.setNeedsLayout() }
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.controllerConnected = !GCController.controllers().isEmpty
            }
        }
        picker.onVisible = { [weak self] _ in self?.view.setNeedsLayout() }
        padLeft.addSubview(controls.dpad)
        padRight.addSubview(controls.face)
        for panel in [plan.left, plan.right, picker.left, picker.right] { view.addSubview(panel) }
        view.addSubview(statusPill)
        if let startup { view.addSubview(startup) }
        // Never stuck behind it: the game reports its menus within seconds.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in self?.startupDone() }
    }

    /// Melee's own aspect, which its menus keep (src/pc/widescreen.c).
    private static let meleeAspect: CGFloat = 73.0 / 60.0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width, h = view.bounds.height
        let safe = view.safeAreaInsets
        let landscape = w > h
        plan.landscape = landscape
        picker.landscape = landscape

        if landscape {
            MeleeCoreSetPictureTop(0)
            MeleeCoreSetHUDTop(-1)
            game.view.frame = view.bounds
            padLeft.frame = view.bounds
            padRight.frame = view.bounds
            // The D-pad and buttons over the game's bottom corners, clear of
            // the notch and the home indicator.
            let pad = min(h * 0.42, 210)
            let bottom = h - max(safe.bottom, 8) - pad
            controls.dpad.frame = CGRect(x: max(safe.left, 16), y: bottom, width: pad, height: pad)
            controls.face.frame = CGRect(x: w - max(safe.right, 16) - pad, y: bottom, width: pad, height: pad)
            // The picks across the bottom, over the fight.
            plan.left.frame = CGRect(x: 0, y: h - plan.barHeight(width: w, safe: safe), width: w,
                                     height: plan.barHeight(width: w, safe: safe))
            plan.right.frame = .zero
            // The fighter grid in the bands beside the 4:3 menus.
            let band = max((w - h * Self.meleeAspect) / 2, 170)
            picker.left.frame = CGRect(x: 0, y: 0, width: band, height: h)
            picker.right.frame = CGRect(x: w - band, y: 0, width: band, height: h)
        } else {
            // During a fight the game view fills the screen (widescreen mode
            // 3, melee_host.c): the HUD's percentages in a strip at the top, the
            // picture below it, and the scene drawn on above and below to fill
            // the screen, under the picks. Menus stay 4:3.
            let gameView = view.bounds
            // The strip is the bottom quarter of a Melee-shaped picture as
            // wide as the screen (HUD_STRIP_TOP in widescreen.c). Menus have
            // no HUD: their picture starts at the top.
            let picture = w / Self.meleeAspect
            let hudStrip = inMatch ? picture * 0.25 : 0
            let pictureTop = safe.top + hudStrip
            MeleeCoreSetPictureTop(h > 0 ? Float(pictureTop / h) : 0)
            MeleeCoreSetHUDTop(inMatch && h > 0 ? Float(safe.top / h) : -1)
            // The picks and the fighter grid start below the picture, clear
            // of the game's "Waiting for P1 to pick" line at its foot.
            let top = pictureTop + picture * 0.95
            let below = CGRect(x: 0, y: top, width: w, height: h - top)
            let leftBand = CGRect(x: 0, y: top, width: w / 2, height: h - top)
            let rightBand = CGRect(x: w / 2, y: top, width: w / 2, height: h - top)
            let pad = min(w * 0.44, (h - top - safe.bottom) * 0.85, 260)
            game.view.frame = gameView.integral
            padLeft.frame = leftBand
            padRight.frame = rightBand
            // Clear of the home indicator.
            let area = h - top - safe.bottom
            controls.dpad.frame = CGRect(x: (leftBand.width - pad) / 2, y: (area - pad) / 2, width: pad, height: pad)
            controls.face.frame = CGRect(x: (rightBand.width - pad) / 2, y: (area - pad) / 2, width: pad, height: pad)
            plan.left.frame = below
            plan.right.frame = .zero
            picker.left.frame = below
            picker.right.frame = .zero
        }
        // The status pill: near the top, over the screen's title, where it
        // leaves the game's own bottom line (an invite link) readable.
        statusTop = max(safe.top, 10) + 4
        let pillWidth = min(w - 32, statusPill.preferredWidth, 520)
        let pillHeight: CGFloat = 40
        statusPill.frame = CGRect(x: (w - pillWidth) / 2, y: statusTop, width: pillWidth, height: pillHeight)
        startup?.frame = view.bounds
        // Over the game in landscape, the controls are see-through.
        controls.dpad.alpha = landscape ? 0.7 : 1
        controls.face.alpha = landscape ? 0.75 : 1
        showControls()
    }

    /// A game controller is connected: the on-screen D-pad and buttons are not
    /// needed. The picks stay, and the controller moves through them as
    /// through the game's own list.
    private var controllerConnected = !GCController.controllers().isEmpty {
        didSet { if controllerConnected != oldValue { view.setNeedsLayout() } }
    }

    /// The game is drawing its menus: the startup overlay goes.
    func startupDone() {
        startup?.finish()
        startup = nil
    }

    /// A fight is on: every pick is a tap, so the D-pad and buttons are
    /// put away until the menus come back.
    var inMatch = false {
        didSet {
            guard inMatch != oldValue else { return }
            plan.overGame = inMatch
            view.setNeedsLayout()
        }
    }

    /// The picks and the fighter grid are taps: while the grid is up, or the
    /// picks in landscape, they replace the controls. During a fight none are
    /// shown.
    func showControls() {
        let hidden = controllerConnected || inMatch || picker.isShowing || (plan.landscape && plan.isShowing)
        padLeft.isHidden = hidden
        padRight.isHidden = hidden
    }
}

/// Holds controls without taking touches itself: in landscape it spans the
/// game, and only the D-pad or buttons inside it should answer.
final class PassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
