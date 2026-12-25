# Segue app

The macOS app: how to build it, and what helps when working on it. Releases are in [docs/RELEASING.md](../docs/RELEASING.md).

Requires macOS 26 or later, Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd app
xcodegen generate                       # after every pull; Segue.xcodeproj is not in git
open Segue.xcodeproj                    # or build from the terminal:
xcodebuild -project Segue.xcodeproj -scheme Segue -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Segue.app

cd SegueKit && swift test               # SegueCore unit tests, headless
```

## Signing and permissions

macOS ties permissions to the app's code signature. The default build is ad-hoc signed, so its signature changes on every build and macOS forgets Segue's permissions each time. To keep them:

1. Sign in to Xcode with your Apple ID (Xcode › Settings › Accounts). A free account is enough.
2. `cp Local.xcconfig.example Local.xcconfig` and set `DEVELOPMENT_TEAM` to your team ID.
3. `xcodegen generate` and build again.

To start over with permissions: `tccutil reset All io.github.kkoichi276052.segue`.

## Settings

The settings people change are in the [user guide](../docs/GUIDE.md#settings). These are the ones Segue writes for itself, and the debug switches. Change one with `defaults write io.github.kkoichi276052.segue <key> <value>`, then relaunch.

| Key | Type | Default | What it does |
|---|---|---|---|
| `KeepPanelOnScreen` | bool | `false` | Keep the panel on screen but transparent while hidden |
| `ScreenRecordingSkipped` | bool | `false` | Set when window previews are turned down in setup or the tour |
| `SetupReadyPending` | bool | `false` | Set while previews are being turned on, which needs a relaunch, so setup can say they're ready; cleared at the next launch |
| `TourSeen` | bool | `false` | The tour was finished or ended, so the menu doesn't offer it again; Settings › General still starts it. `defaults delete io.github.kkoichi276052.segue TourSeen` offers it again |
| `PreviewsNoteShows` | int | `0` | How many times a switcher has said window previews are off and where to turn them on; it stops at 3. `defaults delete io.github.kkoichi276052.segue PreviewsNoteShows` shows it again |
| `TourProgress` | data | none | Where a paused tour is; written by Segue, removed when the tour ends. `defaults delete io.github.kkoichi276052.segue TourProgress` starts the next tour from the beginning |
| `TourUnattendedLaunches` | int | `0` | Launches that opened a paused tour untouched; at 3 it stops opening at launch (the menu still offers Continue Tour…) |
| `AssistHintsShown`, `AssistUsed` | int / bool | `0` / `false` | How many times a snap has hinted that its key with ⇧ (⌃⇧⌘ H) adds a window beside it; stops after 3 or once snap assist is used |
| `DebugKeyLog` | bool | `false` | Log raw modifier and navigation key events (never typed text) |
| `DebugHideOnly` | string | none | The bundle ID of the one app a workspace switch may hide, so `scripts/e2e.sh` never hides yours |
| `DebugDisableSkyLight`, `DebugDisableAXWindowID` | bool | `false` | Pretend a private call is missing, to exercise its fallback |

## Localization

Segue is in English and Japanese, and follows the language macOS gives it (System Settings › General › Language & Region, where Segue can also get its own language). Each module has a `Localizable.xcstrings` String Catalog; the app's Info.plist text is in `Segue/InfoPlist.xcstrings`.

- `localizedList(_:)` joins names in a sentence, `localizedNameSeparator` in a compact run.
- Building in Xcode adds new strings to the catalogs (`SWIFT_EMIT_LOC_STRINGS` in `Segue.xcconfig`); translate them there. A command-line build only records them, in the `.stringsdata` files under `build/DerivedData`, which `xcrun xcstringstool sync` merges into a catalog.
- The first build after a language first appears in a catalog may leave it out of the package bundles; build again.
- To try a language: Settings › General › Language, or for one launch `build/DerivedData/Build/Products/Debug/Segue.app/Contents/MacOS/Segue -AppleLanguages '(ja)'`, or with `--render-preview` (below).

## Logs

```sh
/usr/bin/log stream --info --predicate 'subsystem == "io.github.kkoichi276052.segue"'
```

In zsh, `log` is a shell builtin, so use the full path.

## Checks that print and exit

Run the binary directly to print diagnostics without showing any UI. Launched from a terminal this way, macOS applies the terminal's permissions, not Segue's.

```sh
B=build/DerivedData/Build/Products/Debug/Segue.app/Contents/MacOS/Segue
$B --help                 # all options
$B --render-preview /tmp/s.png --sample 40 --query doc   # for example: draw the switcher offscreen
```

The tour's hands-on checks are in [TOUR-CHECKLIST.md](TOUR-CHECKLIST.md).
