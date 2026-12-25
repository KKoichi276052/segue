# Contributing to Segue

Thanks for your interest. Segue is maintained by one person in their spare time, so please read this first. It saves time on both sides.

## License of contributions

Segue is licensed under the [GNU General Public License v3.0](LICENSE). By submitting a pull request, you agree that your contribution is licensed under the same license. There is no contributor agreement to sign, and you keep the copyright to your work.

## Questions, ideas and bugs

- **Questions and ideas:** use GitHub Discussions.
- **Bugs:** open an issue. Please include:
  - your Segue version, macOS version and Mac model (Settings › About › Copy copies all three);
  - your displays (built-in only, or which external displays);
  - which permissions Segue has (Device Control and Data Access or Accessibility, Screen Recording);
  - any key remappers or window tools you run (Karabiner, kanata, Rectangle, AltTab, Raycast and so on);
  - the steps to reproduce it, what you expected and what happened;
  - logs, if you can: `/usr/bin/log stream --info --predicate 'subsystem == "io.github.kkoichi276052.segue"'`.
- **Security issues:** don't open a public issue. Report them privately through the repository's Security tab ("Report a vulnerability").

Issues are usually read once a week. A reply may take a while; that doesn't mean it was ignored.

## Scope

Segue switches windows, saves and brings back window layouts, and snaps and moves windows, all from the keyboard. It deliberately leaves out:

- extensions or plugins, commands, clipboard history and snippets, and anything else that makes it a general launcher or a file manager;
- automatic tiling;
- managing macOS Spaces (a workspace is Segue's own saved layout);
- the Mac App Store, and syncing workspaces between Macs.

Feature requests outside that scope may be declined, even good ones. That keeps the app small and the project maintainable.

## Pull requests

- **Small fixes** (typos, clear bugs with an obvious fix): open a pull request directly.
- **Features and larger changes:** open an issue or discussion first, and wait for an OK before writing the code, so your work isn't wasted.
- **Window handling and private APIs** (`SegueSystem`): changes here are hard to test across macOS versions and setups, so they need a clear explanation of what you tested and on which macOS versions.
- Keep each pull request to one change, and follow the style of the code around it.
- Add or update tests in `SegueCore` where the change has logic that can be tested without macOS.
- Make sure the tests pass and the app builds. One script runs the `SegueCore` tests, generates the Xcode project and builds the app, the same checks CI runs on a pull request:

```sh
app/scripts/check.sh
```

- Fill in the pull request template, especially how you tested the change.

Build setup, signing and permissions are explained in [app/README.md](app/README.md).
