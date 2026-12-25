# Security policy

Segue asks for powerful macOS permissions: Device Control and Data Access (Accessibility on macOS 26) to move and focus other apps' windows, and optionally Screen Recording for window images. A flaw in Segue could let something else misuse those permissions, so security reports are taken seriously.

## Reporting a vulnerability

**Please don't open a public issue or discussion.** Report it privately on GitHub instead:

1. Go to the repository's **Security** tab.
2. Choose **Report a vulnerability**, or go straight to <https://github.com/KKoichi276052/segue/security/advisories/new>.

Please include:

- what the problem is and what an attacker could do with it;
- the steps to reproduce it, or a proof of concept;
- the Segue version and macOS version you tested on.

## What to expect

Segue is maintained by one person in their spare time.

- You'll get a reply within about a week saying whether the report was received and understood.
- A fix is prepared privately and released as soon as it's ready. The time this takes depends on how serious and how complex the problem is.
- Once a fixed version is out, the advisory is published. You're credited in it unless you'd rather not be.

Please give a reasonable amount of time for a fix before disclosing the problem publicly.

## Supported versions

Only the latest release gets security fixes. Please check that the problem still happens in the latest release before reporting it.

## Scope

In scope, for example:

- the update mechanism: anything that could make Segue install an update that wasn't published here;
- another app or process using Segue to control windows, read window contents or send keys without the user's consent;
- window images being written to disk (Segue keeps them in memory only);
- window images, window titles or saved workspaces being sent over the network;
- the files Segue saves, such as workspaces and settings, if reading them could make Segue do something harmful.

What Segue saves on purpose: to find the same windows again, saved workspaces and windows in drawers keep each window's app, title and position, and launcher ranking keeps app bundle IDs and usage timestamps, in `~/Library/Application Support/Segue/` (`workspaces.json`, `stash.json`, `stash-windows.json` and `launch-history.json`). Those files staying on your Mac is intended; them leaking somewhere else is in scope.

Out of scope:

- attacks that already need administrator rights, or full control of the user's account;
- bugs in macOS itself (please report those to Apple);
- crashes or hangs with no security impact (please open a normal issue).
