<p align="center"><img src="app/Branding/segue-icon.svg" width="96" alt=""></p>

<h1 align="center">Segue</h1>

<p align="center"><strong>A keyboard-driven window manager for macOS.</strong></p>

<p align="center">macOS 26 or later · <a href="LICENSE">GPL-3.0</a></p>

Switch windows, find browser tabs, arrange your screen and save layouts — all from the keyboard, in one app.

## Install

**[Download the latest DMG](https://github.com/KKoichi276052/segue/releases/latest)** and drag Segue to Applications, or [build from source](app/README.md).

On first launch, a short tour asks for **Device Control and Data Access** (Accessibility on macOS 26) to manage windows and keys, and optional **Screen Recording** for window thumbnails instead of app icons.

### Recommended: make Caps Lock your Control key

Segue's default shortcuts are designed for this setup. Your left little finger holds ⌃ on Caps Lock, your thumb adds ⌘ or ⌥, and your right hand stays on H J K L, so you can snap windows and use drawers without stretching or leaving the home row.

Set it in System Settings › Keyboard › Keyboard Shortcuts… › Modifier Keys: choose **Control** for Caps Lock.

## Why Segue

- **Stay on the keyboard.** Switch windows from the home row, snap one to the left, then pick what goes on the right without reaching for the mouse.
- **One app for the whole task.** The launcher, window switcher and layout tools work together. Find a window in the launcher and snap it into place or send it to another display right from the search results.

## Features

| Feature | Shortcut | What it does |
| --- | --- | --- |
| [Workspaces](#workspaces) | ⌥ Tab | Save and switch between window layouts. Each workspace can have a different layout on each display. |
| [Window switcher](docs/DEMOS.md#window-switcher) | ⌘ Tab | Switch between individual windows, minimize or close a window, or quit an app. |
| [Snapping and Snap Assist](#snap-assist) | ⌃⌘ H / L | Snap left or right. Add ⇧ to choose a window for the remaining space. |
| [Launcher](docs/DEMOS.md#launcher) | ⌥ Space | Search windows, apps and browser tabs. Snap, move or close a window from the results. |
| [Workspace composer](docs/DEMOS.md#workspace-composer) | N during ⌥ Tab | Arrange outlines of windows and apps before moving anything. |
| [Drawers](docs/DEMOS.md#drawers) | ⌃⌥ H / L / K / J | Park a window off a screen edge and slide it back with the same shortcut. |
| [Move and resize](docs/DEMOS.md#move-and-resize) | ⌃⌥ / ⌃⌥⇧ | Move or resize the window under the pointer without clicking. Off by default. |
| [Customizable shortcuts](docs/DEMOS.md#customizable-shortcuts) | Settings | Change any shortcut in its feature’s settings. |

[All eight demos](docs/DEMOS.md) · [User guide and shortcuts](docs/GUIDE.md)

### Workspaces

A workspace saves the arrangement of windows on one screen. Arrange your editor and browser side by side, for example. Hold **⌥**, press **Tab**, select **Save this screen** and release **⌥**.

Next time, hold **⌥** and press **Tab** to choose the workspace. Release **⌥** and Segue opens any apps that aren't running and puts the windows back in place.

To use the workspace on another display, press **D** while still holding **⌥**. Segue fits the layout to the new screen. You can also [save a different layout for each display](docs/GUIDE.md#multiple-displays), giving your editor half the screen on your laptop and two thirds on an external monitor.

[![Use ⌥ Tab to restore Zed and Chrome side by side with the Kyoto itinerary open](docs/demos/workspaces.webp)](docs/demos/workspaces.mp4)

### Snap Assist

Press **⌃⌘ L** to snap a window to the right. Press again for ⅔ of the screen, then ⅓. Add **⇧** to the shortcut to search for a window to fill the space on the left. Press **Return** to place it or **⌘ Return** to place it and save the layout as a workspace.

[![Cycle through three widths, then use snap assist to place Zed beside Chrome](docs/demos/snapping.webp)](docs/demos/snapping.mp4)

## Privacy

Segue runs only on your Mac, with no telemetry. Its only network request is a daily update check to GitHub (turn it off in Settings › General › Updates). Saved workspaces, drawers and app launch history stay in `~/Library/Application Support/Segue/`; see [`SECURITY.md`](SECURITY.md) for the full list.

## Uninstall

Turn off **Launch at Login** in Settings › General and quit Segue (windows in drawers come back on screen). While Segue is still in Applications, clear its permissions and saved data (including workspaces), then move Segue to the Trash:

```sh
tccutil reset All io.github.kkoichi276052.segue
rm -rf ~/Library/Application\ Support/Segue ~/Library/Caches/io.github.kkoichi276052.segue
defaults delete io.github.kkoichi276052.segue
```

## Contributing

Report bugs in [Issues](https://github.com/KKoichi276052/segue/issues), share ideas or questions in [Discussions](https://github.com/KKoichi276052/segue/discussions), and report security vulnerabilities privately via [`SECURITY.md`](SECURITY.md). Before sending a pull request, read [`CONTRIBUTING.md`](CONTRIBUTING.md).

## License

Free software under the [GNU General Public License v3.0](LICENSE).
