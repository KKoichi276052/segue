# Segue user guide

Every key and setting in Segue. The [README](../README.md) has the overview, and the Keyboard Shortcuts menu in the menu bar lists every key.

## Workspaces: ⌥ Tab

A workspace is a saved layout of the windows on one screen. Hold ⌥ and press Tab to see your workspaces as small maps, most recently used first, then release ⌥ to bring one back: its windows return to where you left them, and apps that aren't open are opened.

| Key | What it does |
|---|---|
| Hold ⌥, press Tab | Show your workspaces; release ⌥ to bring the selected one back |
| Tab, ⇧ Tab, arrows, H J K L | Move the selection (H J K L as in vim: ← ↓ ↑ →) |
| Quick ⌥ Tab | Go back to the previous workspace without showing anything |
| Save this screen (last card) | Save the windows you can see as a new workspace |
| S on a workspace | Replace it with the windows you can see now |
| N | Compose a new workspace without moving windows (on any card) |
| delete twice | Delete the selected workspace |
| D | Move the switcher to the next display |
| Z | Undo the last switch (shown when there is one to undo) |
| esc | Cancel |

A workspace is one screen. Saving takes the windows on the display with the focused window that are at least half uncovered, and bringing one back places its windows on that display (D picks another display first). Each workspace remembers a layout for every display, so the same workspace fits your laptop screen and an external one; see [Multiple displays](#multiple-displays).

**Which windows come back.** Until you quit Segue, a workspace brings back the very windows it was saved from, even after their titles change. A window that has closed, or any window after Segue restarts, is found by its title; once one comes back by its exact title, Segue remembers it too. When several of an app's windows could be the one, the rest of the workspace comes back first, and then Segue asks: the space is outlined with the selected window's image in it (with Screen Recording), over a list of that app's windows.

| Key | While Segue asks for a window |
|---|---|
| ▲ ▼, Tab | Select a window |
| Type | Filter the list by title |
| return | Put the window in the outlined space |
| esc | Clear what you typed, then leave the space as it is |

Clicking elsewhere, or using another of Segue's keys, leaves the remaining spaces as they are. Segue remembers your choice until the window closes, you save the workspace again, or you quit Segue. An app added to a workspace without a window takes any of its windows, without asking. Until you've chosen, the workspace's map shows the app's icon instead of an image.

**When something is missing.** A pill at the top names the windows that didn't come back and why: on another desktop (they're left there), in full screen, not open, not chosen, or not accepting their place. It also gives the keys to try again, such as ⌥ Tab. Only one workspace comes back at a time; asking for another meanwhile says so.

**Undoing a switch.** Press Z during ⌥ Tab to put back the windows the last switch moved, on any display. Windows that were minimized and apps that were hidden go back to that, and the window you were using gets the keyboard again. Pressed while a workspace is still coming back, Z stops it first.

- A window you've moved, resized or minimized since the switch stays as you left it, and apps and windows the switch opened stay open.
- A window that's now closed, in full screen or on another desktop can't go back; a pill names it.
- Only the last switch can be undone, once, until the next switch, a change of displays, or you quit Segue. Which windows were behind which isn't restored.

Each map shows its windows' latest images (with Screen Recording), or their app icons and titles, and a dashed outline for a window that isn't open. Under the map are its apps, with how many windows an app has when there are several. When another workspace has the same apps, the title of a window that tells them apart is there instead. Workspace Preview in the menu adds a big map of the selected workspace, in one of three sizes. A new workspace takes the next free number; to change it, drag the workspace in Settings › Workspaces.

**Hiding other apps.** When a workspace leaves part of the display free, windows of other apps would show around it, so bringing one back hides those apps, as ⌘ H does. Choose one in ⌘ Tab or the Dock to show it again; Z and quitting Segue also show them. To keep an app beside a workspace every time, save it in the workspace.

- An app covered by the workspace isn't hidden.
- Hiding takes all of an app's windows, so an app stays if it has a window in the workspace, on another display or desktop, or in a drawer, and while it has a dialog or floating panel open.
- Apps you open afterwards stay.

## Multiple displays

Segue is built for working across displays, and for a laptop that's sometimes docked and sometimes not.

- **A layout for each display.** A workspace keeps a separate layout for every display you save it on, so it can be three columns on a 27-inch display and two halves on the laptop. Saving on one display keeps the others.
- **Fits a display it hasn't seen.** On a display with no saved layout, a workspace comes back fitted from its most recent one. A window that won't shrink small enough keeps its edge, and the windows beside it make room instead of overlapping. If making room shows that a neighbor has a least size too, Segue adjusts once more when that clears the overlap or keeps the window on the display; otherwise they can still overlap, or run off its edge.
- **Choose where, without focusing it first.** During ⌥ Tab, D moves the switcher to the next display; the workspace you pick comes back on, or is saved from, that display.
- **Send a window across.** ⌃⌘ . sends the focused window to the next display (⌃⌘ , the previous one) at the same place and size, so a left half stays a left half. In the launcher, it sends the selected window.
- **Follows you.** The switchers and the launcher open on the display you're working on. Windows in drawers slide in on the display you're working on and move when their display is unplugged.

## Workspace composer

Plan a new workspace without moving anything. Press **N** during ⌥ Tab (on any card; the hints at the bottom show it), or choose **New Workspace** in the launcher. The display dims and a search opens: add windows or apps (running or not) as outlines, place them, and press return. Only then do the real windows move, and apps that aren't open are opened.

| Key | What it does |
|---|---|
| ← → ↑ ↓ | Half of the display on that side; press again for ⅔, then ⅓ |
| U I J K | Top-left, top-right, bottom-left or bottom-right quarter |
| F | The whole display |
| ⇧ arrows / ⌥ arrows | Resize / move by a twelfth of the display |
| A | Add another window or app |
| Tab or a digit | Select another one |
| delete | Take the selected one off |
| return | Save as a new workspace and arrange the windows |
| esc | Close without saving (asks first when something is placed) |

The snap keys (⌃⌘ H and the others) place the selected outline too. You can also drag an outline or its edges; they snap to a grid of twelfths and to each other.

## Snap assist: ⌃⌘⇧ H

Build a layout from the windows already on screen. Add ⇧ to a snap key: **⌃⌘⇧ H** snaps the window to the left half and outlines the space beside it with a search box. Type an open window or any app, running or not, and press return: it moves there (an app opens a window first), and the next free space is offered. Filling the last space ends the run. It works with every snap key except ⌃⌘ return.

A window already where that key puts it stays there: ⌃⌘ H, then ⌃⌘⇧ H, keeps the left half and fills beside it. During the run, the snap keys resize the last window placed (⌃⌘ H again for ⅔).

| Key | What it does |
|---|---|
| ⌃⌘⇧ H L U I J K | Snap the window (or keep it there), then outline the space beside it |
| return | Move the chosen window or app there |
| Tab | Choose another free space |
| ⌘ Z | Undo the last window placed |
| ⌘ return | Place the selected row, save the windows as a new workspace and end the run |
| esc, or a click elsewhere | Stop; windows stay where they are |

## Launcher: ⌥ Space

One search for open windows, apps and browser tabs from Safari and Chrome-based browsers (Helium included). Before you type, **Suggestions** shows the apps you use most, **Recent Tabs** up to 3 tabs you opened from the launcher that are still open, and **In Drawers** what's in your drawers. Results come in groups, **Windows**, **Apps** and **Browser Tabs**, with the best match's group first. When more than five windows match, **Show 2 more windows** (or however many are left) lists the rest; the workspace composer and snap assist have it too. Apps include the web apps Chrome-based browsers install. One letter matches only where a word starts.

| Key | What it does |
|---|---|
| ⌥ Space | Open the launcher |
| ▲ ▼ | Move through the results |
| return | Switch to the window, open the app, or show the tab |
| esc | Clear the search, then close |
| ⌃⌘ H L / ⌃⌘ return / ⌃⌘ U I J K | Snap the selected window into place |
| ⌃⌘ . / ⌃⌘ , | Send the selected window to the next / previous display |
| ⌘ N / ⌘ ⇧ N | New window of the selected app / private window of the browser |
| ⌘ M | Minimize the selected window |
| ⌘ W twice | Close the selected window |
| ⌘ Q twice / ⌘ R twice | Quit / restart the selected app |
| ⌘ , | Open Segue's Settings (typing “seg” also finds a **Segue Settings** row) |

A row that asks before acting turns red.

**Ranking.** Apps you open from the launcher, or switch to with ⌘ Tab (counting less), rank higher over time. Segue keeps their bundle IDs and how often and recently you used them in `~/Library/Application Support/Segue/launch-history.json`; Settings › Launcher › Launcher history › Clear History… clears it. Recent Tabs are kept in memory only, never on disk.

**Browser tabs** need permission for each browser. The launcher never brings up macOS's permission question itself (it would cover the launcher): a browser not yet allowed shows in Settings › Launcher with an **Allow…** button, and the launcher says so once. To take permission back, switch the browser off under Segue in System Settings › Privacy & Security › Automation, or run `tccutil reset AppleEvents io.github.kkoichi276052.segue` to be asked again.

## Window switcher: ⌘ Tab

Replaces the macOS app switcher while Segue runs. It shows every window, so two windows of the same app are two separate entries. You can also tidy up without leaving it.

| Key | What it does |
|---|---|
| Hold ⌘, press Tab | Show your windows; release ⌘ to switch |
| Tab, ⇧ Tab, arrows, H J K L | Move the selection (H J K L as in vim: ← ↓ ↑ →) |
| Quick ⌘ Tab | Go back to the previous window |
| M | Minimize the selected window and stay in the switcher |
| W twice | Close the selected window |
| Q twice / R twice | Quit / restart its app |
| esc | Cancel |

W, Q and R ask on the first press; any other key keeps the window or app. R quits the app, then opens it again once it has quit. M doesn't ask, and the switcher stays open, so M, Tab, M clears away several windows without switching to any.

Long titles are shortened to fit their cards, keeping the words that tell an app's windows apart. The selected window's full title is below the cards.

Quitting Segue gives you the normal macOS ⌘ Tab back.

## Snapping

| Key | What it does |
|---|---|
| ⌃⌘ H / ⌃⌘ L | Left or right half; press again for ⅔, then ⅓ |
| ⌃⌘ return | Fill the screen (not macOS full screen) |
| ⌃⌘ U / I / J / K | Top-left, top-right, bottom-left or bottom-right quarter |
| ⌃⌘ . / ⌃⌘ , | Send it to the next / previous display, at the same place and size |

Add ⇧ to a snap key for [snap assist](#snap-assist--h).

## Drawers

Park a window in a drawer just off a screen edge and slide it in when you need it. Good for a terminal, notes or chat. There's one drawer per screen edge.

| Key | What it does |
|---|---|
| ⌃⌥ H L K J | Put the front window in the left / right / top / bottom drawer, then slide it in and out |
| Same keys in the launcher | Put the selected window or app in that drawer, by name |

Replacing what's in a drawer asks first. In the launcher, the **In Drawers** group lists each drawer with something in it, and search finds windows in drawers too: return slides one in, another drawer's key moves it there, and ⌘ ⌫ twice empties its drawer.

A window in a drawer stays out of Mission Control when it's its app's only open window: Segue hides the app, as ⌘ H does, until you slide the window back in. If the app has another window open, or a floating panel such as a call window, Segue leaves the app visible and parks the window at the edge of the screen instead, so Mission Control still shows it.

Drawers survive a restart: if the window is gone, the key finds the app's window or opens the app. Quitting Segue puts hidden windows back on screen and keeps the drawers; when Segue starts again, they go back in. Drawers › Release All in the menu forgets them.

## Move and resize with the pointer

Hold **⌃⌥** and move the pointer to move the window under it, with no click. Hold **⌃⌥⇧** to resize it from the nearest corner. Let go with the pointer at the left or right edge of the screen to snap the window to that half, or in a corner for that quarter; an outline shows where it will land. Off by default: turn on **Move Windows with ⌃⌥** in the menu bar.

Holding the keys alone does nothing, so ⌃⌥ H still puts a window in a drawer. Pressing a key while holding them stops the move until you let go.

## Tour, window previews and the menu bar

- **The tour.** On first launch, a small panel in the middle of the main display asks for Device Control and Data Access (needed) and window previews (optional, needing one restart). Then it walks you through ⌘ Tab, saving and bringing back a workspace, the launcher, a snap, and snap assist, one step at a time, with your own windows and keys. It never takes the keyboard, so Skip and End Tour are also in Settings › General, where Take the Tour starts it again any time. Closing the panel, quitting or restarting pauses it; it picks up where it was at the next launch, or from Continue Tour… in the menu. With VoiceOver, Switch Control or Full Keyboard Access on, a setup window opens instead.
- **Window previews** (pictures of your windows in ⌘ Tab and ⌥ Tab, instead of app icons) need Screen Recording. If you turned them down during the tour, turn them on in Settings › Switcher or from Turn On Window Previews… in the menu.
- **Key hints:** along the bottom of each switcher and the launcher, keycaps show the keys that work on what's selected, most useful first. Those that don't fit are left out.
- **The menu bar item** shows warnings (for example, a key another app has taken; choose one to go where it's fixed), Drawers, Workspace Preview, Show Minimized Windows, Move Windows with ⌃⌥, Launch at Login, Settings…, a Keyboard Shortcuts menu listing every key (choose one to change it) and a Debug menu. You can hide it; then ⌘ , in the launcher, or opening Segue again, opens Settings.
- **Every shortcut can be changed** in Settings, on the pane for its feature. Every setting is listed below.

## Settings

Most of these are in **Settings…** in the menu, where changes apply at once. They can also be changed with `defaults write io.github.kkoichi276052.segue <key> <value>`, then relaunch.

| Key | Type | Default | What it does |
|---|---|---|---|
| `TapHotkey` | string | `option+space` | The key that opens the launcher (empty turns it off), for example `ctrl+option+space` |
| `ShiftSnapFills` | bool | `true` | ⇧ with a snap key snaps the window (or keeps it where that key put it), then opens snap assist beside it |
| `SnapLeftHotkey`, `SnapRightHotkey`, `SnapFullHotkey` | string | `ctrl+command+h`, `ctrl+command+l`, `ctrl+command+return` | Snap the focused window; an empty string turns one off |
| `SnapTopLeftHotkey`, `SnapTopRightHotkey`, `SnapBottomLeftHotkey`, `SnapBottomRightHotkey` | string | `ctrl+command+u`, `+i`, `+j`, `+k` | Snap the focused window to a quarter |
| `DisplayNextHotkey`, `DisplayPreviousHotkey` | string | `ctrl+command+period`, `ctrl+command+comma` | Move the focused window (or the selected row in the launcher) to the next or previous display; an empty string turns one off |
| `StashLeftHotkey`, `StashRightHotkey`, `StashTopHotkey`, `StashBottomHotkey` | string | `ctrl+option+h` (`l`, `k`, `j` for right, top, bottom) | Put the window in front in that edge's drawer (the selected row in the launcher), then show and hide it; an empty string turns one off |
| `MoveWithModifiers` | bool | `false` | Move and resize the window under the pointer while holding the modifiers below (also Move Windows with ⌃⌥ in the menu) |
| `MoveModifiers`, `ResizeModifiers` | string | `ctrl+option`, `ctrl+option+shift` | The modifiers that move and resize; only exactly these count; an empty string turns one off |
| `ShowDelayMs` | int | `100` | How long ⌥ Tab or ⌘ Tab is held before the switcher shows (0–250) |
| `FocusBehindOnClose` | bool | `true` | When closing the focused window leaves its app with no window, the window in front gets the keyboard (also in Settings › Windows) |
| `SearchBrowserTabs` | bool | `true` | The ⌥ Space launcher finds tabs in Safari and Chrome-based browsers (also in Settings) |
| `ShowMinimizedWindows` | bool | `true` | `false` leaves minimized windows out of the window switcher (also Show Minimized Windows in the menu) |
| `WorkspacePreviewSize` | string | `large` | The large preview's size: `small`, `medium` or `large` (also in the menu under Workspace Preview) |
| `WorkspacePreview` | string | `cards` | `large` shows a big map of the selected workspace above smaller cards (also Workspace Preview in the menu) |
| `NavigationKeys` | string | `hjkl` | Four keys that move the selection during ⌥ Tab and ⌘ Tab, as ← ↓ ↑ → (vim's order); an empty string turns them off; W, M, Q, R, S, N, D and Z can't be used (also in Settings › Switcher) |
| `AppleLanguages` | array | none | Segue's language (`["en"]` or `["ja"]`; none follows macOS), read on launch (also in Settings › General › Language) |
| `SUEnableAutomaticChecks` | bool | `true` | Check for updates once a day (Settings › General › Updates); Sparkle keeps it |
| `ShowMenuBarIcon` | bool | `true` | Show the menu bar item; turned off, it still shows while there's a warning, and ⌘ , in the launcher or opening Segue again opens Settings (also in Settings › General) |
| `AskToMoveToApplications` | bool | `true` | Opened from outside an Applications folder, Segue offers to move itself there; Don't ask again turns it off (offered only where Segue can stay, not on the disk image) |
