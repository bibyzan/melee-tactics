# iOS app (Swift)

Melee Tactics as a native iPhone and iPad app. It has the same game and the same features as the
browser page, in a native shell:

- the disc picker, with the disc remembered for later launches (or dropped into the app's folder
  in Files or Finder),
- the on-screen D-pad, A, B and Start in the space beside or below the game,
- the pick list as big tappable buttons, split across the side bands in landscape,
- the fighter grid with each fighter's stock icon read from the disc, and the online menu's rows
  as buttons,
- online play against phones **and browsers** through the same lobby server: a WebRTC data channel,
  relayed through the server when the two sides cannot connect directly,
- invite links through the share sheet,
- the RESOLUTION setting, remembered between launches, with a fallback to the default if a launch
  never reaches the game.

## How it fits together

```
MeleeTactics.app (Swift, UIKit)              MeleeCore.framework (C/C++, CMake + Ninja)
  main.swift ── MeleeCoreRunApp ──────────▶  SDL_RunApp → SDL's scene delegate
  GameHost ◀── choose_disc / attach ───────  melee_host.c ─ src/pc/main.c (aurora, the game)
  PlanOverlay, FighterPicker ◀── plan / fighters ── pc_plan_ui / pc_fighter_ui
  LinkManager, LinkSession ◀── link_* ────────────── pc_link_* (src/pc/link.h)
  TouchControls ── MeleeCoreSetPad ──────────────▶  pc_touch_set_pad
  InviteURLBridge.m: a runtime subclass of SDL's scene delegate that hands invite URLs to Swift
```

The game is compiled exactly as on every other platform. Its C goes through GCC for the decomp's
big-endian disc structs (`tools/gcc_ios_launcher.py`, which on a Mac uses Homebrew's GCC and has
Apple's clang assemble the result for the device or the simulator). `-DMELEE_SHELL=ON` builds
it as a framework with `platforms/shell/melee_host.c` in place of the desktop's `plan_ui.c` and `link.c`.
`platforms/shell/melee_host.h` is the whole interface between the two halves, and it mirrors the browser
page's `Module` hooks, so a change to one host carries over to the other.

## Build and run

Needs Xcode, and:

```sh
brew install gcc cmake ninja rustup
rustup default stable
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

Open `platforms/ios/MeleeTactics.xcodeproj` and run the MeleeTactics scheme. The first build phase
runs `build_core.sh`, which builds `MeleeCore.framework` for the platform being built into
`build/ios-iphonesimulator` or `build/ios-iphoneos`. The first build fetches and builds the
dependencies and takes several minutes; later ones rebuild only what changed. To build the core
alone:

```sh
platforms/ios/build_core.sh iphonesimulator   # or iphoneos
```

Dawn is only published prebuilt for devices. For the simulator, `tools/ios_sim_retarget.py`
relabels the same arm64 objects as simulator ones, so the simulator works on Apple Silicon Macs.

The bundle ID is `com.benrasmussen.meleetactics`, the same form as CliffCrack's, signed with team
`9BD5CYJ2VD`. Register it under Identifiers on developer.apple.com (or let Xcode do it) before
creating the app in App Store Connect.

## Settings

In the iOS Settings app, under Melee Tactics:

- **Lobby server**: `https://melee-tactics.fly.dev/` unless changed. Phones and browsers that use
  the same server can play each other.
- **Always go through the server**: the page's `?relay=1`.
- **Choose another disc next launch**.
- **Environment**: `MELEE_*` switches from `docs/testing.md`, as `NAME=VALUE` separated by spaces.

## Invite links

A lobby's Share row opens the share sheet with `https://<server>/?join=ROOM`. A friend without
the app joins from a browser. `meleetactics://join/ROOM` always opens the app.

For the https link to open the app on iPhones that have it (a universal link):

1. Start the server with `APPLE_APP_IDS=TEAMID.com.benrasmussen.meleetactics`. It then serves
   `/.well-known/apple-app-site-association` for invite links only.
2. In Xcode, add the Associated Domains capability with `applinks:melee-tactics.fly.dev` (or your
   server). This needs a paid developer team, so the project leaves it off by default.

## Differences from the browser

- The game renders through Metal (Dawn), at 2x by default. The page defaults to 1x on phones.
- A game controller works alongside the touch controls, through SDL.
- There is no "Preparing graphics" status. The pipeline cache ships seeded
  (`initial_pipeline_cache.db`), as in the desktop builds.
