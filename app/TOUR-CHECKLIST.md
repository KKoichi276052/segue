# Tour hands-on checklist

The checks for onboarding that need someone at the Mac: permissions, real key presses, focus, relaunches and VoiceOver. The unit tests (`cd SegueKit && swift test`, `TourTests`) cover the cards, what counts, and what the panel says.

**Time.** About 45 minutes. Tick each box (`- [x]`) and add notes after it; for a failure, write what you did and what happened.

## Before you start

Build this branch signed (copy your `Local.xcconfig` into `app/`), as in [README.md](README.md). Quit every other Segue first (`pkill -x Segue`): two copies would compete for ⌘ Tab, and share a bundle ID in System Settings.

**A true first launch** (sections 1 and 2). Back up first: `defaults export io.github.kkoichi276052.segue ~/segue-defaults.plist`. Then:

```sh
pkill -x Segue
tccutil reset All io.github.kkoichi276052.segue
defaults delete io.github.kkoichi276052.segue
open build/DerivedData/Build/Products/Debug/Segue.app
```

Restore afterwards with `defaults import io.github.kkoichi276052.segue ~/segue-defaults.plist`, and turn your usual Segue's switches back on if needed.

**Just the tour again** (sections 3 and on), keeping permissions: `defaults delete io.github.kkoichi276052.segue TourSeen; defaults delete io.github.kkoichi276052.segue TourProgress`, then the menu's Take the Tour….

## 1. The setup card

- [ ] First launch: no setup window; the panel shows centred on the main display (the one with the menu bar), a little above the middle: "Command your workspace from the keyboard" as a large headline centred under the sketch, then two rows, Control windows (Turn On…, filled blue) and Window previews (optional) ("Pictures of your windows in the switchers, kept in memory only.", Not Now, Turn On…), "Previews need Segue to restart once." under the rows, and a Later button bottom right. No step dots.
- [ ] Control's Turn On…: the pane opens, the helper shows beside it, and the tour panel is hidden while Settings is in front. Click another app: the helper hides and the panel comes back, Control's row saying "Waiting for Segue's switch…".
- [ ] Drag Segue in and turn the switch on: within a second or two the helper goes, the panel comes back with Control ticked (just its title, no "On.") and Window previews' Turn On… filled, and ⌘ Tab is already Segue's switcher, not Apple's.
- [ ] If the switch is on but nothing happens: after about 8 s the helper says "Switch already on?" with Relaunch Segue. After the relaunch, the setup card is back with Control ticked and "Welcome back." under the rows.
- [ ] Later (or the close button) on the setup card, then quit and reopen: the setup card is back. Press ⌥ Space meanwhile: the setup card comes forward, no setup window.

## 2. Window previews, and the one restart

- [ ] With Screen Recording off: the setup card's Window previews row says "Pictures of your windows in the switchers, kept in memory only." with Not Now and Turn On…, without dwelling on the restart.
- [ ] Previews' Turn On…: its pane with the helper; the row then offers Not Now and Restart Segue. Turn the switch on and choose macOS's Quit & Reopen: Segue comes back on step 1, "Switch windows", with "Welcome back." and window pictures in ⌘ Tab.
- [ ] Same, but with the row's Restart Segue (or the helper's Relaunch Segue): also comes back on step 1.
- [ ] Not Now (or the helper's Skip): straight to step 1 once control is on; the menu still offers Turn On Window Previews…; the next tour doesn't ask again (its row says Off, with Turn On…).
- [ ] Turn On… without turning the switch on, then Restart Segue: the setup card comes back, previews still to decide.
- [ ] No step ever asks for previews; nothing between steps restarts Segue.

## 2a. Turned down: the way back (Not Now on previews first)

- [ ] ⌘ Tab during the tour: no "No window pictures?" line in the key hints.
- [ ] The last card ("You're set") has a Window previews row with Turn On… (not filled; Done is). Turn On… opens their pane with the helper.
- [ ] After the tour, ⌥ Tab puts "No window pictures? Turn them on in Settings › Switcher." first in the key hints, and ⌘ Tab "Previews: Settings › Switcher" after its first two, 3 times in all; the 4th doesn't. ⌥ Space never shows it.
- [ ] Settings › Switcher: Window previews with Turn On…, which opens the setup window on previews. Once on (after the restart): the row says On.

## 3. The keyboard stays yours (most important)

- [ ] With the panel showing, type in a text editor: every key lands in the editor.
- [ ] Hold ⌘ Tab and ⌥ Tab: both switchers behave exactly as without the tour, and show above the panel.
- [ ] Open the launcher and click Skip on the panel: the launcher keeps its search field focused, or closes as it would for any outside click; typing never goes to the panel.
- [ ] Click Skip and End Tour with another app in front: each acts on the first click, and that app stays in front.
- [ ] The panel opens centred on the main display (the one with the menu bar), a little above the middle, wherever the pointer is; it grows downward as cards change, so its title stays put.
- [ ] Drag the panel by its background: it moves and stays there for the rest of the tour.

## 4. The six steps, with two windows and no workspaces

Close all but two windows. Delete any saved workspaces first (Settings › Workspaces), or note which numbers you have.

- [ ] Each card: a title, keycaps, a short instruction, a status. No "Step n of 6" text, just dots; only the close button in the corner.
- [ ] Step 1 also shows H ←, J ↓, K ↑, L →. Change the navigation keys in Settings › Switcher and replay the tour. The new keys appear in that order. With the field empty, the hint mentions only the arrow keys.
- [ ] Step 1: a quick ⌘ Tab completes it; so does a hold. Cancelling with esc doesn't.
- [ ] Step 2: ⌥ Tab, let go on ＋ Save this screen: completes with "Saved as workspace 1". A quick ⌥ Tab doesn't save. Saving from the composer (N during ⌥ Tab) also completes it.
- [ ] Step 3: move the windows, then hold ⌥, Tab to the workspace saved in step 2 and let go: completes, and the windows go back.
- [ ] Step 3 with one of its windows in full screen: the others go back, the pill names that one and the keys to try again, and the step stays open. Leave full screen and try again: it completes.
- [ ] Step 4: opening the launcher changes the status to "Now type a name…"; choosing an app completes it. Choosing Segue Settings doesn't.
- [ ] Step 5: the snap key moves the window and completes it. With Segue Settings in front, the snap doesn't count. No "⌃⇧⌘ H lets you choose the next window" pill shows over the tour.
- [ ] Step 6, Snap and fill: the card shows ⌃⇧⌘ H (your snap key with ⇧). Pressing it snaps the window and outlines the space beside it; the status turns to "Now type a window or app and press Return.". Choosing the other window moves it there and completes the step, with "Filled. It ends once the display is full, or with esc.". The card never mentions ⌘ return.
- [ ] Step 6 with ⇧ with a snap key turned off (Settings › Windows): the card says the snap assist key is off, with Change Keys and Skip.
- [ ] After each check, the next card comes only once you've let go of the keys, or at once with Next.
- [ ] The last card: "You're set" and "Every key can be changed in Settings.", Open Settings (opens Settings › Windows, or the pane with a key that has a problem, and ends the tour) and Done.
- [ ] Above it, six tiles come in one by one, none spilling into the next, each with your keys; the steps you did get a green check, skipped ones stay faint. It plays once and stops.

## 5. Blocked, stuck and lost

- [ ] With no windows open, step 1 says to open one, and offers Skip.
- [ ] Turn the launcher key off (Settings › Launcher, delete), then start the tour and skip to step 4: it says the key is off and offers Change Keys…, which opens Settings on the pane with the problem.
- [ ] Wait 20 s on a step without doing anything: a hint replaces "Waiting for…".
- [ ] Skip step 2: step 3, with no workspaces saved, is blocked; save one with ⌥ Tab and it unblocks within a second.
- [ ] Mid-tour (say on step 3), turn Segue's switch off in System Settings: the tour closes and "Segue lost its permission" shows. Turn it back on from there, then Continue Tour… in the menu: the setup card with Control ticked moves straight on to step 3.

## 6. Pausing, resuming, ending, and the menu

Each of these on step 5, Snap a window, with steps 1 to 3 done and step 4 skipped. After each, the tour should come back on step 5 with "Welcome back." in its status, its dots showing step 5, and the last card's recap still ticking steps 1 to 3 and leaving step 4 faint.

- [ ] Close button, then quit and reopen.
- [ ] Quit from the menu bar item, reopen.
- [ ] `pkill -x Segue`, reopen.
- [ ] `pkill -9 -x Segue` (a crash), reopen.
- [ ] Log out and back in with Launch at Login on.
- [ ] Do step 5's snap and quit within 1.8 s, before the next card: it comes back on step 6.
- [ ] While paused: the menu says Continue Tour…, and Settings › General says "Tour paused: Snap a window" with End Tour and Continue Tour, both working.
- [ ] Leave a paused tour alone for 3 launches in a row: the 4th launch doesn't open it; Continue Tour… is still in the menu. Doing anything in it (a gesture, a button) starts the count again.
- [ ] End Tour (panel or Settings), Done, or Open Settings: the tour is seen; it doesn't open at launch, and the menu has no tour item. Settings › General › Take the Tour starts again at step 1.
- [ ] Settings › General while running: Skip Step (not on the setup card) and End Tour work and match the panel; starting from Settings closes Settings first.
- [ ] `open -a Segue --args --no-input` without control: the setup window, no tour.

- [ ] Progress from a five-step build: pause on Save this screen in a build before this one, then open this one: it comes back on Save this screen (step 4 of 6), then Bring it back, then Snap and fill, which that build didn't have.
- [ ] Progress from before the new order: in a build with the launcher as step 2, do step 1, skip step 2 and pause on Snap a window, then open this one: it comes back on Snap a window (step 3 of 6), then Snap and fill, Save this screen and Bring it back. The switch and the launcher don't come again, and the recap shows the tiles in the new order.

## 7. Accessibility and appearance

- [ ] With VoiceOver on, a first launch opens the setup window, not the tour; same with Full Keyboard Access.
- [ ] VoiceOver (tour started from the menu) announces "Step n of 6", the title, keys and line for each card, and each status change, without moving focus from your app.
- [ ] Full Keyboard Access: Settings › General's tour buttons are reachable with Tab.
- [ ] Light and dark mode, Increase Contrast: the panel, keycaps and tinted button read well.
- [ ] Each card's animation loops smoothly and matches its card: the drag into System Settings, the previews, ⌘ Tab, the launcher, your snap key's direction, the space beside it filled, Save this screen, and bringing back the right number. It uses your keys (change the launcher key and look).
- [ ] Reduce Motion (System Settings › Accessibility › Display): the animation stops on one frame, and starts again when it's turned off.

## Results

| Section | Pass / fail | Notes |
|---|---|---|
| 1 Control | | |
| 2 Previews | | |
| 3 Keyboard | | |
| 4 Steps | | |
| 5 Blocked | | |
| 6 Menu | | |
| 7 Accessibility | | |

macOS version, build (`git rev-parse --short HEAD`), date:
