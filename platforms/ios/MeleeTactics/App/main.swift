// SPDX-License-Identifier: GPL-3.0-or-later
// Melee Tactics for iOS. The game itself is MeleeCore.framework (the same C as
// every other platform); this app is its host, as the browser page is in a
// browser. SDL's UIKit app delegate runs the app from here.
import Foundation
import MeleeCore

GameHost.shared.install()
exit(MeleeCoreRunApp(CommandLine.argc, CommandLine.unsafeArgv))
