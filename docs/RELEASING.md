# Releasing

For the maintainer only. This is how the official builds are signed, notarized and published, and it needs the maintainer's Developer ID, notarization credentials and update signing key. You don't need any of it to build Segue or to contribute: see [app/README.md](../app/README.md).

Releases are DMGs on GitHub Releases, signed with a Developer ID and notarized by Apple, so they open without a Gatekeeper warning and keep their permissions across updates. The DMG's Finder window says to drag Segue to Applications, and the disk image uses Segue's icon; opened from anywhere but an Applications folder, Segue offers to move itself there (not in Debug builds). The Mac App Store isn't an option: Segue uses private APIs and needs an event tap, which the App Store sandbox doesn't allow.

One-time setup (needs a paid Apple Developer Program membership):

1. **Developer ID certificate:** Xcode › Settings › Accounts › your team › Manage Certificates › + › Developer ID Application. Only the team's Account Holder can create it. Back up the certificate and its private key (Keychain Access › Export, as .p12) somewhere safe.
2. **Notarization credentials:** make an app-specific password at [account.apple.com](https://account.apple.com) › Sign-In and Security, then store it in the keychain:
   ```sh
   xcrun notarytool store-credentials segue-notary --apple-id <your Apple ID> --team-id <team ID>
   ```
   It asks for the app-specific password.
3. **Update signing key** (Sparkle): every update is signed with an EdDSA key whose public half is `SUPublicEDKey` in `app/project.yml`. Its private half is in the login keychain under the account `segue`; on another Mac, import it there. Back it up with the Developer ID certificate, and delete the exported file. Export it outside the checkout, never into it: tools that snapshot the working tree (editor and agent checkpoints) can copy untracked files into `.git`, and `.gitignore` is only a backstop.
   ```sh
   SPARKLE=app/build/ReleaseData/SourcePackages/artifacts/sparkle/Sparkle/bin  # after one release.sh run
   $SPARKLE/generate_keys --account segue -x ~/segue-sparkle-key.txt    # export, to back up; then move it to the backup and delete it
   $SPARKLE/generate_keys --account segue -f ~/segue-sparkle-key.txt    # import, on another Mac
   ```
   Without it, installed copies can't verify an update, and the only way forward is a manual download. Never commit it.
4. **Where updates are served** ([`scripts/distribution.sh`](../app/scripts/distribution.sh)): the feed's address, `SUFeedURL` in `app/project.yml`, is built into every copy and never changes. This repo's GitHub Pages site serves the feed there, from the `gh-pages` branch, which holds nothing else; the DMGs it points to are the files on GitHub Releases. `publish-feed.sh` creates the branch and turns on Pages the first time.

Each release:

1. Raise `CFBundleShortVersionString`, and `CFBundleVersion` by one (a whole number; Sparkle offers an update only when it's higher), in `app/project.yml`, then run `xcodegen generate` in `app/` so the tracked `app/Segue/Info.plist` has them too.
2. Write what's new in `app/ReleaseNotes/<version>.md`, short Markdown that Sparkle's update window shows and the GitHub release uses. Run `app/scripts/check.sh`, then commit and push.
3. Build, sign, notarize and staple, and add the version to the update feed:
   ```sh
   SEGUE_TEAM_ID=<team ID> app/scripts/release.sh            # DMG and appcast.xml in app/build/release/
   SEGUE_TEAM_ID=<team ID> app/scripts/release.sh --publish  # also a draft GitHub release v<version>
   ```
   With `--publish`, it stops before building if anything would make a bad release: changes not committed (including an `Info.plist` that `xcodegen` had to update), a commit that isn't pushed, missing release notes, a tag that exists, or a build number that isn't higher than the live feed's. It runs the `SegueCore` tests first, and treats the feed as missing (a first release) only when its address answers 404; any other failure stops it, so an outage can't drop the feed's history.
4. Try the release build with real windows and keys: `app/scripts/e2e.sh app/build/ReleaseData/Build/Products/Release/Segue.app`. With its own windows, it saves and brings back workspaces, snaps to every part of the display, and puts a window in a drawer, quits Segue and starts it again. It takes about a minute and a quarter, so keep your hands off the keyboard; your workspaces, drawers and settings aren't touched. Then review the draft release on GitHub (notes, the DMG) and publish it.
5. Put the update online: `app/scripts/publish-feed.sh` pushes the feed to where `distribution.sh` says (`--dry-run` shows what it would push). It refuses while the release is a draft or its DMG can't be downloaded without signing in, and unless the DMG in `app/build/release/` is the one attached to the published release (same SHA-256) and matches the feed's signature, so a later test build can't go out in its place. Installed copies see the update at their next daily check, or at once from Check for Updates….

**A bad release.** Remove its `<item>` from `appcast.xml` where the feed is served and push, so nobody else gets it. Sparkle never goes back a version: fix it with a new release with a higher `CFBundleVersion`. Copies that can't start, or can't update, need the fixed DMG downloaded by hand.

`SEGUE_SIGN_IDENTITY=- app/scripts/release.sh` runs everything but signing and notarization, to test the script without a certificate.

The DMG's window is laid out by [dmgbuild](https://github.com/dmgbuild/dmgbuild), pinned in `app/scripts/release.sh` and installed on first use into a venv under `app/build/` with the system `python3` (so the first release needs a network connection). Its settings are in `app/scripts/dmg-settings.py`; `app/scripts/dmg-background.swift` draws the background, and the two must agree on where the icons sit.
