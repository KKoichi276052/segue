#!/bin/zsh
# The checks a pull request and a release need: SegueCore's tests, the Xcode project generated
# from project.yml (with the tracked Info.plist up to date), and an ad hoc build of the app.
# CI (.github/workflows/check.yml) runs this too.
#
#   app/scripts/check.sh
set -euo pipefail

app_dir=${0:A:h:h}
cd $app_dir
step() { print -P "%B==> $*%b" }

step "Testing SegueCore"
(cd SegueKit && swift test --quiet)

step "Generating the project"
xcodegen generate --quiet
# project.yml is the source of Info.plist; a version bump there must be committed to both.
git diff --quiet -- Segue/Info.plist ||
  { print -u2 "Segue/Info.plist is out of date with project.yml: commit what xcodegen just wrote."; git --no-pager diff --stat -- Segue/Info.plist >&2; exit 1; }

# Its own build folder, so the ad hoc build never replaces a signed Debug build in build/DerivedData
# (permissions are tied to the signature).
step "Building Segue (Debug, ad hoc signed)"
xcodebuild -project Segue.xcodeproj -scheme Segue -derivedDataPath build/CheckData -quiet build \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=

step "All checks passed"
