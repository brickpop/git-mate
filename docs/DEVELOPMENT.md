# Developing GitMate

How to build, test and work on GitMate. For using it, see the [README](../README.md); for
making a release, [RELEASE.md](RELEASE.md).

## Requirements

The Command Line Tools are enough; Xcode isn't needed. They must ship Swift 6.4 or newer
(`swift --version`):

    xcode-select --install

The project is checked on Linux with the Swift in `.swift-version` (6.4). A newer Swift on
the Mac builds too: the recipes print a one-line note saying so. Warnings are errors here, and a
newer Swift can warn about things 6.4 doesn't; if one stops the build, paste it to the team. An
older Swift stops the recipes with how to update.

`just lint` uses `swift format` from the toolchain; if your toolchain lacks it, install it with
`brew install swift-format`.

GitMate has no package dependencies. If one is added, it is pinned in `Package.resolved`, which
builds read without ever resolving new versions: edit `Package.swift`, run `swift package resolve`,
and commit both files.

## Build

Run `just` with no arguments to list the recipes. The ones you want on a Mac:

| Recipe | What it does |
|---|---|
| `just app` | Builds `build/GitMate.app`, signed ad-hoc with the hardened runtime. This is the one to use day to day. |
| `just fixtures` | Runs a debug build on the core's fixtures: one repo in each state, answered by a fake git. |
| `just build` | The release: `build/GitMate.app` signed with `$GITMATE_SIGN_ID`, and `build/GitMate.zip` holding it, both verified. See [RELEASE.md](RELEASE.md). |
| `just release-adhoc` | What CI publishes while there is no signing identity: every check of `just build` except the signer, then `build/GitMate.zip` holding the ad-hoc app. |
| `just test` | Runs the core tests and the tests of `tools/`. |
| `just lint` | Checks the project's rules (no Apple-only imports in the core, no entitlements, Info.plist) and the formatting. |

GitMate builds for Apple silicon (arm64) only; Intel isn't supported by the macOS 27 Command Line
Tools. To sign for distribution, put a code-signing identity in your keychain and set `GITMATE_SIGN_ID` to it
(`security find-identity -v -p codesigning` lists them). The bundle identifier is a variable at
the top of the `justfile`. The version is the latest `vX.Y.Z` tag reachable from your commit, or
`0.0.0` with none (`just print-version`); a release is made by pushing that tag (see
[RELEASE.md](RELEASE.md)).

Ad-hoc builds are signed with the hardened runtime but with no identity, so macOS forgets the
app's permissions after each one. That is normal for `just app`.

The package is two modules: `GitMateCore` holds the logic, `GitMateApp` is the macOS shell, and
the manifest adds the shell only when it runs on macOS.

The app icon is rendered from an SVG with `tools/make-icons.sh`: see
[Resources/Icons/README.md](../Resources/Icons/README.md).

## Development

The core can be built and tested on Linux, though GitMate ships for macOS only. On Linux there is no app: `just app`, `just fixtures`, `just build` and `just release-adhoc` stop with a message.

To work that way, run `just setup-swift` once. It installs the pinned Swift toolchain into
`~/.cache/gitmate` without root, and every download is checked against `tools/swift-linux.lock`;
`just test` and `just lint` then use that toolchain. The lock pins Linux aarch64 builds.

To see the window in every state without real repos, `just fixtures` runs a debug build on the
core's fixtures (one repo per state, answered by a fake git).

## Continuous integration

`.github/workflows/ci.yml` runs on every push to `main` and every pull request: `just lint`,
`just test` and `just app` on macOS, on GitHub's `xcode-27` image, whose default Xcode is 27 with Swift 6.4.
Pull requests always use that image; pushes to `main` may use another runner through the
repository variable `MACOS_RUNNER`. The build stops with a clear message if the runner's Swift
is older than 6.4. CI doesn't run on Linux: GitMate ships for macOS only, and Linux is only where
the team runs the core's tests. Releases are made by
`.github/workflows/release.yml`: see [RELEASE.md](RELEASE.md), which also covers what CI pins
and the runners' limits.
