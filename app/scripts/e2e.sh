#!/bin/zsh
# End-to-end checks of workspaces, snapping and drawers: the real app, real key presses and real
# windows (its own, not yours). Run it before a release, on a Mac where Segue has its permissions.
#
#   app/scripts/e2e.sh [path/to/Segue.app]    default /Applications/Segue.app
#   app/scripts/e2e.sh --speed <windows> [path/to/Segue.app…]
#
# It takes the keyboard and the main display for about a minute and a half: don't type or click
# meanwhile. Segue quits first and opens again at the end. The copy being tested keeps its
# workspaces and drawers in a temporary folder, and gets the default snap and drawer keys for that
# launch only, so your workspaces, drawers and settings aren't touched. It has to be signed like
# the Segue you gave the permissions to, and the terminal needs Accessibility to press keys. The
# first time a new copy runs, macOS asks about recording the screen: answer, and run this again.
#
# Hiding other apps around a workspace: only a second test app can be hidden, never yours.
# Snapping: the halves, a left half's ⅔ and ⅓, the quarters and the whole display. Drawers: the
# left one, with a window of an app that has others open and with an app's only window; sliding in
# and out, quitting, and starting again. Not covered: snap assist, moving windows between
# displays, the other drawers, and drawers from the launcher.
#
# --speed times switching instead, with that many test windows (6 for a few, 48 for dozens): keys
# to focus, rapid taps, typing straight after a tap, thumbnails, browser tabs, and idle CPU and
# memory. Give it several apps to compare them. It takes about a minute for each.
set -euo pipefail

scripts=${0:A:h}
test=($scripts/e2e.swift)
extra=()
if [[ ${1:-} == --speed ]]; then
  [[ ${2:-} == <4-> ]] || { print -u2 "--speed needs a number of windows, at least 4."; exit 2; }
  test=(-parse-as-library $scripts/speed.swift ${scripts:h}/SegueKit/Sources/SegueCore/Timing.swift)
  extra=($2)
  shift 2
fi
apps=(${@:-/Applications/Segue.app})
apps=(${apps:A})
for app in $apps; do
  binary=$app/Contents/MacOS/Segue
  [[ -x $binary ]] || { print -u2 "No Segue at $app."; exit 2; }
  # An older Segue would ignore --data and use your own workspaces.
  "$binary" --help | grep -q -- '--data <folder>' || { print -u2 "$app is too old for this: it has no --data."; exit 2; }
done

running() { pgrep -x Segue >/dev/null }
quit_segue() {
  running || return 0
  pkill -TERM -x Segue || true   # quits the normal way: windows in drawers come back on screen
  for _ in {1..50}; do running || return 0; sleep 0.2; done
  print -u2 "Segue didn't quit."; return 1
}

work=$(mktemp -d)
yours=""
cleanup() {
  trap - EXIT INT TERM
  quit_segue || true
  [[ -z $yours ]] || open -g "$yours" || print -u2 "Open Segue again yourself: $yours"
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# The test windows' own app: Segue finds windows by their app, so they need a bundle.
tester=$work/SegueE2E.app
mkdir -p $tester/Contents/MacOS $work/data
cat > $tester/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.kkoichi276052.segue-e2e</string>
  <key>CFBundleName</key><string>Segue E2E</string>
  <key>CFBundleExecutable</key><string>SegueE2E</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
swiftc -swift-version 5 -o $tester/Contents/MacOS/SegueE2E $test
# Another app, the only one the Segue being tested may hide around a workspace.
other=$work/SegueE2EOther.app
cp -R $tester $other
plutil -replace CFBundleIdentifier -string io.github.kkoichi276052.segue-e2e-other $other/Contents/Info.plist
plutil -replace CFBundleName -string "Segue E2E Other" $other/Contents/Info.plist

pid=$(pgrep -x Segue | head -1 || true)
[[ -z $pid ]] || yours=$(ps -o comm= -p $pid | sed 's|/Contents/MacOS/Segue$||')
quit_segue

print "Testing $apps. Don't type or click for about a minute and a half per app."
started=$(date '+%Y-%m-%d %H:%M:%S')
if (( $#extra )); then
  $tester/Contents/MacOS/SegueE2E "$work/data" $extra $apps && passed=1 || passed=0
else
  $tester/Contents/MacOS/SegueE2E "$apps[1]" "$work/data" && passed=1 || passed=0
fi
if (( ! passed )); then
  print -u2 "\nSegue's log:"
  /usr/bin/log show --start "$started" --info --debug --style compact --predicate \
    'subsystem == "io.github.kkoichi276052.segue" AND (category == "app" OR eventMessage BEGINSWITH "raw ")' >&2 || true
  exit 1
fi
