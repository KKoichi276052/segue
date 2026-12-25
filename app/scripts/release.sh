#!/bin/zsh
# Builds a release of Segue: a Developer ID signed, notarized and stapled DMG.
# See docs/RELEASING.md for the one-time setup.
#
#   app/scripts/release.sh            build, sign, notarize; the DMG lands in app/build/release/
#   app/scripts/release.sh --publish  the same, then a draft GitHub release for v<version>
#
# Either way it also writes the update feed (appcast.xml) with this version added, signed with
# the Sparkle key; app/scripts/publish-feed.sh puts it online (where: scripts/distribution.sh).
# Release notes come from app/ReleaseNotes/<version>.md: the GitHub release's text, and what
# Sparkle's update window shows.
#
# Environment:
#   SEGUE_TEAM_ID         Apple Developer team ID (required unless signing ad hoc)
#   SEGUE_SIGN_IDENTITY   default "Developer ID Application"; "-" signs ad hoc, for testing the script
#   SEGUE_NOTARY_PROFILE  notarytool keychain profile, default "segue-notary"
#   SEGUE_SKIP_NOTARIZE=1 skip notarization (always skipped when signing ad hoc)
#   SEGUE_SPARKLE_ACCOUNT keychain account of the Sparkle EdDSA key, default "segue"
set -euo pipefail

publish=0
for arg in "$@"; do
  case $arg in
    --publish) publish=1 ;;
    *) print -u2 "Unknown argument: $arg"; exit 2 ;;
  esac
done

identity=${SEGUE_SIGN_IDENTITY:-Developer ID Application}
team=${SEGUE_TEAM_ID:-}
profile=${SEGUE_NOTARY_PROFILE:-segue-notary}
sparkle_account=${SEGUE_SPARKLE_ACCOUNT:-segue}
notarize=1
dmgbuild_version=1.6.5
[[ ${SEGUE_SKIP_NOTARIZE:-0} == 1 || $identity == - ]] && notarize=0

app_dir=${0:A:h:h}
source $app_dir/scripts/distribution.sh
data=$app_dir/build/ReleaseData
out=$app_dir/build/release
cd $app_dir

live_feed=""
cleanup() { rm -f "${live_feed:-}"; }
trap cleanup EXIT

if [[ $identity != - && -z $team ]]; then
  print -u2 "Set SEGUE_TEAM_ID to your Apple Developer team ID."; exit 1
fi
step() { print -P "%B==> $*%b" }

step "Generating the project"
xcodegen generate --quiet

# What's being released, from the Info.plist xcodegen just wrote from project.yml.
plist=$app_dir/Segue/Info.plist
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $plist)
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' $plist)
feed_url=$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' $plist)
dmg=$out/Segue-$version.dmg
notes=$app_dir/ReleaseNotes/$version.md
tag=v$version
step "Segue $version ($build)"

# Everything that can stop a release is checked here, before the long build and notarization.
# Sparkle installs an update only if its build number is higher than the running one's.
[[ $build == <-> ]] || { print -u2 "CFBundleVersion must be a whole number, not $build."; exit 1; }
if (( publish )); then
  (( notarize )) || { print -u2 "--publish needs a signed, notarized build."; exit 1; }
  # After xcodegen, so a project.yml version bump that never reached the tracked Info.plist is caught.
  [[ -z $(git status --porcelain) ]] || { print -u2 "Commit or stash your changes first (xcodegen may have just updated Segue/Info.plist from project.yml)."; git status --short >&2; exit 1; }
  [[ -n $(git branch -r --contains HEAD) ]] || { print -u2 "Push $(git rev-parse --short HEAD) first: the GitHub release is made from it."; exit 1; }
  [[ -s $notes ]] || { print -u2 "Write the release notes first: $notes"; exit 1; }
  if git rev-parse -q --verify refs/tags/$tag >/dev/null || gh release view $tag >/dev/null 2>&1; then
    print -u2 "$tag already exists. Raise CFBundleShortVersionString (and CFBundleVersion) in app/project.yml."; exit 1
  fi
elif [[ ! -s $notes ]]; then
  print "No release notes at $notes; the feed's entry has none."
fi

# Only a 404 means there's no feed yet. Anything else (an outage, a redirect loop) stops here:
# going on would write a feed without the earlier entries, and skip the build-number check.
live_feed=$(mktemp)
code=$(curl -sSL -o $live_feed -w '%{http_code}' $feed_url 2>/dev/null) || code=000
case $code in
  200)
    latest=$({ grep -o 'sparkle:version>[0-9]*<' $live_feed || true; } | { grep -o '[0-9]*' || true; } | sort -n | tail -1)
    if [[ -n $latest ]] && (( build <= latest )); then
      print -u2 "Build $build isn't higher than $latest, the latest in $feed_url. Raise CFBundleVersion in app/project.yml."; exit 1
    fi ;;
  404)
    print "No feed at $feed_url yet: this is the first release."
    : > $live_feed ;;
  *)
    print -u2 "Couldn't read the live feed at $feed_url (HTTP $code). Try again once it answers."; exit 1 ;;
esac

# By hash, since the name is ambiguous with two Developer ID certificates. The greps may match
# nothing: that's the message below, not a silent exit from pipefail.
sign_id=""
if [[ $identity != - ]]; then
  sign_id=$(security find-identity -v -p codesigning | { grep -F "\"$identity" || true; } | { grep -F "($team)" || true; } | head -1 | awk '{print $2}')
  [[ -n $sign_id ]] || { print -u2 "No \"$identity\" signing identity for team $team in the keychain."; exit 1; }
fi

step "Testing SegueCore"
(cd SegueKit && swift test --quiet)

step "Building Release"
sign_flags=()
[[ $identity != - ]] && sign_flags=(OTHER_CODE_SIGN_FLAGS=--timestamp)
xcodebuild -project Segue.xcodeproj -scheme Segue -configuration Release \
  -derivedDataPath $data -quiet clean build \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=$identity DEVELOPMENT_TEAM=$team \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO $sign_flags

app=$data/Build/Products/Release/Segue.app
sparkle_bin=$data/SourcePackages/artifacts/sparkle/Sparkle/bin
built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $app/Contents/Info.plist)/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' $app/Contents/Info.plist)
[[ $built == $version/$build ]] || { print -u2 "Built $built, expected $version/$build."; exit 1; }

if [[ $identity != - ]]; then
  # Xcode signs Sparkle.framework on copy but leaves the helpers inside it with Sparkle's own
  # signature, which notarization rejects (no Developer ID, no secure timestamp). Sign them again
  # inside out, as Sparkle's docs describe, then the framework and the app around them.
  step "Signing Sparkle's helpers"
  resign() { codesign --force --sign $sign_id --options runtime --timestamp "$@" }
  sparkle=$app/Contents/Frameworks/Sparkle.framework
  resign $sparkle/Versions/B/XPCServices/Installer.xpc
  resign --preserve-metadata=entitlements $sparkle/Versions/B/XPCServices/Downloader.xpc
  resign $sparkle/Versions/B/Autoupdate
  resign $sparkle/Versions/B/Updater.app
  resign $sparkle
  resign --preserve-metadata=entitlements,flags $app
fi

step "Checking the signature"
codesign --verify --deep --strict --verbose=2 $app
if codesign -d --entitlements - --xml $app 2>/dev/null | grep -q get-task-allow; then
  print -u2 "The app has the get-task-allow entitlement; notarization would reject it."; exit 1
fi

notarize_file() {
  local file=$1 result state id
  step "Notarizing ${file:t} (this takes a few minutes)"
  result=$(xcrun notarytool submit $file --keychain-profile $profile --wait --output-format json)
  state=$(print -r -- $result | plutil -extract status raw -o - -)
  id=$(print -r -- $result | plutil -extract id raw -o - -)
  if [[ $state != Accepted ]]; then
    print -u2 "Notarization $state. Log:"
    xcrun notarytool log $id --keychain-profile $profile >&2
    exit 1
  fi
  [[ $file == *.zip ]] || xcrun stapler staple $file   # a ZIP has nowhere to keep the ticket; its app is stapled instead
}

rm -rf $out && mkdir -p $out
if (( notarize )); then
  # Notarize and staple the app itself, so a copy dragged out of the DMG opens offline too.
  ditto -c -k --keepParent $app $out/Segue.zip
  notarize_file $out/Segue.zip
  rm $out/Segue.zip
  xcrun stapler staple $app
fi

step "Making the DMG"
# dmgbuild lays out the Finder window (background, icon places, the volume icon) by writing
# its .DS_Store directly, without scripting Finder. It's pinned, in a venv under build/.
venv=$app_dir/build/dmgbuild-venv
if ! $venv/bin/dmgbuild --help >/dev/null 2>&1 || [[ $($venv/bin/pip show dmgbuild 2>/dev/null | sed -n 's/^Version: //p') != $dmgbuild_version ]]; then
  rm -rf $venv
  /usr/bin/python3 -m venv $venv
  $venv/bin/pip install --quiet --disable-pip-version-check dmgbuild==$dmgbuild_version
fi
work=$out/dmg-work
mkdir -p $work
swift $app_dir/scripts/dmg-background.swift $work/background.png $work/background@2x.png
$venv/bin/dmgbuild -s $app_dir/scripts/dmg-settings.py -D app=$app -D background=$work/background.png Segue $dmg
rm -rf $work

if [[ $identity != - ]]; then
  codesign --sign $sign_id --timestamp $dmg   # by hash: the name is ambiguous with two Developer ID certificates
fi
if (( notarize )); then
  notarize_file $dmg
  step "Checking Gatekeeper"
  spctl --assess --type open --context context:primary-signature --verbose=2 $dmg
fi

(cd $out && shasum -a 256 ${dmg:t} | tee ${dmg:t}.sha256)  # file name only, so shasum -c works after download

step "Adding $version to the update feed"
# generate_appcast reads the live feed, adds this DMG (signed with the EdDSA key in the
# keychain) and its notes, and keeps every earlier entry.
feed=$out/feed
mkdir -p $feed
[[ -s $live_feed ]] && cp $live_feed $feed/appcast.xml
rm -f $live_feed
cp $dmg $feed/
[[ -s $notes ]] && cp $notes $feed/${dmg:t:r}.md
$sparkle_bin/generate_appcast --account $sparkle_account --maximum-versions 0 --embed-release-notes \
  --download-url-prefix ${download_prefix//\{version\}/$version} $feed
# This build's own entry, not any entry: earlier ones are signed too.
sig=$(xmllint --xpath "string(//*[local-name()='item'][*[local-name()='version']='$build']/*[local-name()='enclosure']/@*[local-name()='edSignature'])" $feed/appcast.xml)
[[ -n $sig ]] || { print -u2 "The feed's entry for build $build isn't signed."; exit 1; }
$sparkle_bin/sign_update --account $sparkle_account --verify $dmg $sig >/dev/null ||
  { print -u2 "The feed's signature for build $build doesn't match ${dmg:t}."; exit 1; }
mv $feed/appcast.xml $out/appcast.xml
rm -rf $feed

if (( publish )); then
  step "Creating a draft release $tag"
  gh release create $tag $dmg $dmg.sha256 --draft --target $(git rev-parse HEAD) \
    --title "Segue $version" --notes-file $notes
  print "Review the draft on GitHub and publish it, then put the feed online: app/scripts/publish-feed.sh"
fi

step "Done: $dmg"
