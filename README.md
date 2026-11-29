<p align="center">
  <img src="Resources/Icons/source/AppIcon.svg" width="128" height="128" alt="GitMate icon">
</p>

<h1 align="center">GitMate</h1>

<p align="center">
  <b>Keep your local Git repos in sync with the fewest clicks.</b><br>
  A native Mac app to fetch, pull, commit and push a set of repos.
</p>

<p align="center">
  <a href="https://github.com/brickpop/git-mate/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/brickpop/git-mate/ci.yml?branch=main&label=CI" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-arm64-black" alt="Apple silicon">
  <img src="https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white" alt="Swift 6.4">
</p>

GitMate shows every repo's state at a glance and turns "commit and push" into typing a message
and pressing **⌘↩** twice. It runs your own `git`, so your config, hooks, SSH agent, credentials
and signing keys keep working.

> [!NOTE]
> GitMate is at its very start: today the app opens an empty window.

## Install

Download `GitMate-<version>.zip` from the
[latest release](https://github.com/brickpop/git-mate/releases/latest), unzip it, and move
**GitMate** to Applications. Each release lists the `.zip`'s SHA-256 next to it.

> [!IMPORTANT]
> GitMate isn't notarized by Apple yet, so macOS blocks it the first time you open it.
> Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.
> You only do this once per version.

Requirements: macOS 14 Sonoma or later, on a Mac with Apple silicon, and `git`.

## Build from source

You need a Mac with Apple silicon, the Command Line Tools with Swift 6.4 or newer (Xcode isn't
needed), and [`just`](https://github.com/casey/just).

```sh
git clone https://github.com/brickpop/git-mate.git
cd git-mate
just app      # build/GitMate.app, signed ad-hoc
just test     # the core tests and the tools' tests
just lint     # the project's rules and the formatting
```

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) has every recipe, working on Linux, and CI.
[docs/RELEASE.md](docs/RELEASE.md) covers signed builds and how a release is published.

## Contributing

Before you send a pull request, run `just lint` and `just test`; CI runs both on Linux and
builds the app on macOS. The code keeps the logic in `GitMateCore`, which builds and is tested on
Linux, and the macOS shell in `GitMateApp`.

## License

GitMate is free software under the [GNU Affero General Public License v3.0](LICENSE).
