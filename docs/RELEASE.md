# Making a release build

The release is `build/GitMate.zip`, which holds `GitMate.app` for Apple silicon (arm64) only;
Intel isn't supported by the macOS 27 Command Line Tools. The app is signed with your own
code-signing identity, with the hardened runtime and no entitlements. There is no notarization,
no App Sandbox and no auto-update.

This page covers the signed build on your own Mac (`just build`). The public release on GitHub
is built by CI, unsigned for now: see [Publishing a release (CI)](#publishing-a-release-ci).

## Once: the tools and the identity

1. Install the Command Line Tools with Swift 6.4 or newer: check with `swift --version` (see
   [DEVELOPMENT.md](DEVELOPMENT.md)). Install `just` with `brew install just`.
2. A code-signing identity in your login keychain. **Recommended: a free Apple Development
   certificate.** Sign in with your Apple ID in Xcode's Settings → Accounts, which creates a
   free "Personal Team", then Manage Certificates → + → Apple Development. If you don't want
   Xcode installed, a teammate who has it can export the certificate to you as a .p12.
   It needs no extra trust step.

   **Or a self-signed certificate**, made in Keychain Access → Certificate Assistant →
   Create a Certificate…, with Certificate Type "Code Signing". A new self-signed
   certificate isn't trusted yet, so it isn't listed as valid, and `just build` stops. Trust it
   once: in Keychain Access, double-click the certificate → Trust → Code Signing: **Always
   Trust**, then close the window and type your password.

   Either way, check that it is listed as a valid identity:

   ```sh
   security find-identity -v -p codesigning
   ```

3. Name it in one place, the environment variable `GITMATE_SIGN_ID`: its full name exactly as
   that list prints it (in quotes), or its 40-character hash. Part of a name, the list number,
   or `-` is refused.

   ```sh
   export GITMATE_SIGN_ID="Apple Development: Your Name (ABCDE12345)"
   ```

## Each release

```sh
just test && just lint
just build
```

`just build` stops at the first check that fails, with a line starting `make-app:`.

| Check | What it proves |
|---|---|
| `GITMATE_SIGN_ID` is one whole valid identity in `security find-identity -v` (its hash or exact name; not `-`) | the identity you named exists and is trusted, checked before the build starts |
| `swift --version` is 6.4 or newer; a newer one prints a note | this Mac's Swift isn't older than the tested one (Linux runs the tests on the `.swift-version` release) |
| Only versions from `Package.resolved` | no dependency changed since review |
| The core tests pass on this Mac's Swift (`swift test`, run alongside the build), before anything is signed | the release compiler runs the tests too, not only Linux's |
| `lipo -archs` is exactly arm64 | it is the Apple silicon build we tested, with nothing else in it |
| `codesign --verify --strict --deep` | the signature covers everything in the app |
| Each architecture's slice has no entitlements, and the hardened runtime is on | the app has only the permissions we reviewed: none |
| The signature isn't ad-hoc, and `codesign -dv` shows its `Authority=` | that identity really signed the app |
| The app unpacked from the `.zip` (`ditto -x -k`) still passes `codesign --verify --strict --deep` | the zip you hand out holds the signed app, its signature intact |

`just lint` checked that there are no entitlements, and Info.plist, before the build.

The version comes only from the release tag: every recipe builds the latest `vX.Y.Z` tag
reachable from your commit, without its `v`, or `0.0.0` when there is none (`tools/version.sh`;
`just print-version` prints it). A build between two releases carries the last release's version.
Tags that aren't `vX.Y.Z`, like `v1.0-beta`, are skipped. The build number is the number of
commits. The bundle id, `gitmate.brickpop.app`, is `bundle_id` there, the only place
it is written. It must not change once people have installed GitMate: macOS keys the app's
settings and permissions by it.

## Publishing a release (CI)

The public release is made by GitHub Actions (`.github/workflows/release.yml`), not on a Mac
of ours. Until there is an identity to sign it with (CEO, 2026-11-29: ad-hoc signed for now), it
publishes the ad-hoc build: `just release-adhoc` runs every check in the table above except the
signer, and makes `build/GitMate.zip` holding the ad-hoc app. Users open it
once with System Settings › Privacy & Security › Open Anyway (see the README).

To publish version 0.2.0, tag a commit on `main` `v0.2.0` and push the tag. Nothing else holds
the version:

```sh
git tag v0.2.0
git push origin v0.2.0
```

The workflow then:

1. stops if the tag isn't `vX.Y.Z` (whole numbers with no leading zeros, like `v0.2.0`), or if
   the tagged commit isn't on `main`;
2. runs `just lint`, the tests of `tools/`, then `just release-adhoc` with the tag's version
   (which runs the core tests on the runner's Swift too);
3. creates the GitHub release `v0.2.0` with `GitMate-0.2.0.zip` and `GitMate-0.2.0.zip.sha256`,
   and notes generated from the merged pull requests.

### Settings, once (the CEO)

In the repository's **Settings › Secrets and variables › Actions**:

| Name | Kind | Value |
|---|---|---|
| `MACOS_RUNNER` | variable, optional | The runner for CI's macOS job on pushes to `main` only. Default `xcode-27`. A runner of yours needs Swift 6.4 or newer selected. |

In **Settings › Rules › Rulesets**, a tag ruleset on `v*` that lets only the CEO create, update
or delete those tags. A pushed `v*` tag publishes a release, so it is the release permission.

### Runners

- **A release is built only on GitHub's own `xcode-27` image**, never on a personal Mac or a
  shared runner. The workflow names no other.
- **Pull requests always run on GitHub's own runners**, never a self-hosted one: code from a fork
  must not reach a machine of ours. `MACOS_RUNNER` applies to pushes to `main` only.
- **The macOS jobs need Swift 6.4 or newer.** They run on GitHub's `xcode-27` image, whose
  default Xcode is 27 with Swift 6.4 ([runner-images#14404](https://github.com/actions/runner-images/issues/14404)).
  With an older Swift, the jobs fail at once with `tools/swift.sh`'s message.
- **`ubuntu-24.04-arm` runners are free for public repositories only.** For a private repository
  they are billed, or the Linux job must move to another runner.

### What is pinned

- GitHub actions (`actions/checkout`, `actions/cache`) are pinned by full commit, with their tag
  in a comment. To update one, take the commit of its new release tag.
- On macOS, `just` is a pinned release whose SHA-256 is checked before it runs
  (`.github/scripts/install-just.sh`).
- **Not pinned:** `just` on CI's Linux job comes from `apt`, at whatever version Ubuntu has that
  day. It runs only the lint and the tests, never the release.
- The runners' images (Xcode, Swift, the OS) are GitHub's, and change when GitHub updates them.

## Other builds

- `just app`: the same app signed ad-hoc, no `.zip`: the one to use day to day (see
  [DEVELOPMENT.md](DEVELOPMENT.md)).

## When something fails

Paste these back to the team:

1. the last 30 lines of `just build`;
2. `swift --version` and `sw_vers`;
3. `security find-identity -v -p codesigning` (it lists names and hashes, no secrets);
4. if the app was built: `codesign -dv --verbose=4 build/GitMate.app` and
   `codesign -d --entitlements - --xml build/GitMate.app`.
