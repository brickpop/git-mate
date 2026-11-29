# GitMate's recipes. Run `just` to list them.
#
# Linux: run `just setup-swift` once; `test` and `lint` then use that toolchain.
# macOS: the Command Line Tools with Swift 6.4 or newer (Xcode isn't needed). `app` and `build`
# need macOS on Apple silicon (arm64) only; Intel isn't supported by the macOS 27 Command Line Tools.

set shell := ["bash", "-euo", "pipefail", "-c"]

# The app's bundle identifier: the only place it is written. It must not change once people
# have installed GitMate: macOS keys the app's settings and permissions by it.
bundle_id := "gitmate.brickpop.app"
# The version and build number, embedded in Info.plist by every recipe. The version is the
# latest vX.Y.Z tag reachable from HEAD (tools/version.sh); 0.0.0 when there is none.
version := `tools/version.sh`
build_number := `git rev-list --count HEAD 2>/dev/null || echo 0`

# Lists the recipes.
default:
    @just --list

alias help := default

# Installs the pinned Swift toolchain for Linux, without root. A second run does nothing.
[group('setup')]
setup-swift:
    tools/setup-swift.sh

# Runs the core tests, then the tests of the scripts in tools/.
[group('check')]
test:
    tools/swift.sh test --only-use-versions-from-resolved-file --disable-automatic-resolution
    tools/test-tools.sh

# Checks the project's rules (no Apple imports in the core, no entitlements, Info.plist) and the formatting.
[group('check')]
lint:
    tools/lint.sh
    tools/swift.sh format lint --strict --recursive Package.swift Sources Tests

# Builds build/GitMate.app, signed ad-hoc with the hardened runtime.
[group('build')]
[macos]
app:
    tools/make-app.sh adhoc "{{ bundle_id }}" "{{ version }}" "{{ build_number }}"

# Builds build/GitMate.app (macOS only).
[group('build')]
[linux]
app:
    @echo "just app needs macOS. On Linux, use just test and just lint." >&2; exit 1

# Runs a debug build on the core's fixtures: one repo in each state, answered by a fake git.
[group('build')]
[macos]
fixtures:
    GITMATE_FIXTURES=1 tools/swift.sh run GitMate

# Runs a debug build on the core's fixtures (macOS only).
[group('build')]
[linux]
fixtures:
    @echo "just fixtures needs macOS. On Linux, use just test and just lint." >&2; exit 1

# Builds the signed release: build/GitMate.app signed with $GITMATE_SIGN_ID, and build/GitMate.zip.
# The core tests run on this Mac's Swift at the same time. See docs/RELEASE.md.
[group('build')]
[macos]
build:
    tools/make-app.sh identity "{{ bundle_id }}" "{{ version }}" "{{ build_number }}"

# The signed release (macOS only). See docs/RELEASE.md.
[group('build')]
[linux]
build:
    @echo "just build needs macOS. On Linux, use just test and just lint." >&2; exit 1

# The public release while it has no signing identity, as CI makes it: the checks of `build`
# except the signer, then build/GitMate.zip holding the ad-hoc app.
[group('build')]
[macos]
release-adhoc:
    tools/make-app.sh adhoc-release "{{ bundle_id }}" "{{ version }}" "{{ build_number }}"

# The ad-hoc public release, as CI makes it (macOS only).
[group('build')]
[linux]
release-adhoc:
    @echo "just release-adhoc needs macOS. On Linux, use just test and just lint." >&2; exit 1

# Prints the version the recipes build, from the latest vX.Y.Z tag.
[group('build')]
print-version:
    @echo "{{ version }}"
