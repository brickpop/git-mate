#!/usr/bin/env bash
# Builds build/GitMate.app on macOS, for Apple silicon (arm64) only, signed with the
# hardened runtime and no entitlements.
#
# Usage: tools/make-app.sh <adhoc|adhoc-release|identity> <bundle id> <version> <build number>
#   adhoc     signs with no identity (`just app`). macOS forgets the app's permissions
#             after each ad-hoc build.
#   adhoc-release  the public release while there is no signing identity (`just release-adhoc`,
#             run by CI): the checks of `identity` except the signer, the core tests on this
#             Mac's Swift, and build/GitMate.zip holding the ad-hoc app.
#   identity  signs with $GITMATE_SIGN_ID, a code-signing identity in your keychain,
#             and then makes build/GitMate.zip (`just build`).
set -euo pipefail

die() {
    echo "make-app: $*" >&2
    exit 1
}

[ $# -eq 4 ] || die "usage: tools/make-app.sh <adhoc|adhoc-release|identity> <bundle id> <version> <build number>"
mode=$1 bundle_id=$2 version=$3 build_number=$4

[ "$(uname -s)" = Darwin ] || die "building GitMate.app needs macOS, with the Command Line Tools (Xcode isn't needed)."
# Apple silicon only: the macOS 27 Command Line Tools ship Swift's support libraries for arm64
# only, so an Intel slice can't link.
[ "$(uname -m)" = arm64 ] || die "GitMate builds on Apple silicon (arm64) only; Intel isn't supported by the macOS 27 Command Line Tools. This Mac is $(uname -m)."
# Values that end up inside Info.plist: keep them to safe characters.
[[ "$bundle_id" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || die "'$bundle_id' is not a bundle identifier"
# The version follows the release tag's rule, X.Y.Z (tools/version.sh).
"$(dirname "$0")/version.sh" "v$version" >/dev/null 2>&1 || die "'$version' is not a version like 1.2.3"
[[ "$build_number" =~ ^[0-9]+$ ]] || die "'$build_number' is not a build number"

name=GitMate

case "$mode" in
adhoc | adhoc-release) sign_id=- ;;
identity)
    sign_id=${GITMATE_SIGN_ID:-}
    # One whole identity, checked before the build, so a typo doesn't cost a full build first.
    # Its message goes through die, so it starts with "make-app:" like every other stop.
    identity_problem=$("$(dirname "${BASH_SOURCE[0]}")/check-sign-identity.sh" "$sign_id" 2>&1) ||
        die "$identity_problem"
    ;;
*) die "mode must be adhoc, adhoc-release or identity, not '$mode'" ;;
esac

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"

swift_version=$(swift --version 2>&1 || true)
echo "make-app: ${swift_version%%$'\n'*}"

# What to clean up, whatever happens, even a failure halfway: the background jobs (and what they
# started) and the temporary folders.
logs=$(mktemp -d)
check=$(mktemp -d)
job_pids=()
job_names=()
cleanup() {
    # ${a[@]+"${a[@]}"} keeps an empty array from tripping set -u in the bash 3.2 macOS ships.
    for pid in ${job_pids[@]+"${job_pids[@]}"}; do
        kill -- "-$pid" 2>/dev/null || true
    done
    rm -rf "$check" "$logs"
}
trap cleanup EXIT

# Starts the job "$1" (an architecture, or "tests") in the background, running the rest of the
# arguments. It is its own process group, so cleanup stops it with everything it started. Its
# output shows as it comes, each line marked "[arm64] " or "[tests] ", and is kept in $logs/<name>.log.
start_job() {
    local name=$1
    shift
    set -m
    ("$@" 2>&1 | tee "$logs/$name.log" | awk -v mark="[$name] " '{ print mark $0; fflush() }') &
    set +m
    job_pids+=("$!")
    job_names+=("$name")
}

# Waits for every job started; the names of those that failed go in failed_jobs.
wait_jobs() {
    local i
    failed_jobs=()
    for i in "${!job_pids[@]}"; do
        wait "${job_pids[$i]}" || failed_jobs+=("${job_names[$i]}")
    done
    job_pids=()
    job_names=()
}

# The build, and in the release modes the core tests, run at the same time, each in its own build
# folder (two SwiftPM runs can't share one). The app is arm64 only (see the check at the top);
# the list of architectures has that one entry.
# Only the versions in Package.resolved, and no resolution at build time.
resolved=(--only-use-versions-from-resolved-file --disable-automatic-resolution)
architectures=(arm64)
build_args=(-c release)
# The macro plugins (SwiftUI's @State) and --triple for the architecture that isn't this Mac's:
# see tools/swift-build-args.sh.
sdk=$(xcrun --show-sdk-path) || die "can't find the macOS SDK (xcrun --show-sdk-path). Install the Command Line Tools."
swiftc=$(xcrun -f swiftc) || die "can't find swiftc (xcrun -f swiftc). Install the Command Line Tools."
host_arch=$(uname -m)
set_args() { # the build arguments for architecture $1, into args: its own scratch path
    args=("${build_args[@]}" --build-system native --scratch-path ".build/make-app-$1" "${resolved[@]}")
    local arg
    while IFS= read -r arg; do
        args+=("$arg")
    done < <(tools/swift-build-args.sh "$1" "$host_arch" "$sdk" "$swiftc")
}
echo "make-app: building for ${architectures[*]}"
for arch in "${architectures[@]}"; do
    set_args "$arch"
    start_job "$arch" tools/swift.sh build "${args[@]}"
done
# The release is built by this Mac's Swift, so the core's tests run on it too, alongside the
# builds. Nothing is signed or packaged unless they pass.
if [ "$mode" = identity ] || [ "$mode" = adhoc-release ]; then
    echo "make-app: running the core tests on this Mac's Swift, while it builds"
    start_job tests tools/swift.sh test --scratch-path .build/make-app-tests "${resolved[@]}"
fi
wait_jobs
for failed in ${failed_jobs[@]+"${failed_jobs[@]}"}; do
    if [ "$failed" = tests ]; then
        die "the core tests failed on this Mac's Swift, so no release was built (their output is above, marked [tests])"
    fi
done
for failed in ${failed_jobs[@]+"${failed_jobs[@]}"}; do
    die "the $failed build failed (its output is above, marked [$failed])"
done

binaries=()
for arch in "${architectures[@]}"; do
    set_args "$arch"
    binaries+=("$(tools/swift.sh build "${args[@]}" --show-bin-path)/GitMate")
done

app="build/$name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "${binaries[0]}" "$app/Contents/MacOS/GitMate"
# Exactly arm64: an x86_64 (or any other) slice means something built what we don't ship.
archs=$(lipo -archs "$app/Contents/MacOS/GitMate")
[ "$archs" = arm64 ] || die "the app's binary must be arm64 only, but it has: $archs"
echo "make-app: $(lipo -info "$app/Contents/MacOS/GitMate")"
# The app icon (CFBundleIconFile).
[ -f Resources/AppIcon.icns ] || die "Resources/AppIcon.icns is missing"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
sed -e "s/@BUNDLE_ID@/$bundle_id/" -e "s/@NAME@/$name/" -e "s/@VERSION@/$version/" -e "s/@BUILD_NUMBER@/$build_number/" \
    Resources/Info.plist >"$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign --force --options runtime --timestamp=none -s "$sign_id" "$app"
codesign --verify --strict --deep "$app"

# Read back what was signed, for each architecture's slice: no entitlements at all, and the
# hardened runtime on.
for arch in "${architectures[@]}"; do
    signed=$(codesign -d --arch "$arch" --entitlements - --xml "$app" 2>/dev/null) ||
        die "could not read the signed entitlements of the $arch slice"
    if grep -q '<key' <<<"$signed"; then
        die "the $arch slice is signed with entitlements, but GitMate has none. Signed: $signed"
    fi
    # codesign's output is read whole first, then matched. Piping it into `grep -q` breaks under
    # pipefail: grep stops at its first match, codesign gets SIGPIPE writing the rest, and the
    # pipeline fails even though the line was there.
    info=$(codesign -dv --arch "$arch" "$app" 2>&1) || die "couldn't read the $arch slice's signature"
    grep -qE 'flags=0x[0-9a-f]+\([^)]*runtime' <<<"$info" ||
        die "the $arch slice is signed without the hardened runtime"
    echo "make-app: $arch: no entitlements, hardened runtime on"
done
echo "make-app: built $app ($bundle_id $version, build $build_number)"

if [ "$mode" = identity ]; then
    # The identity really signed it: an ad-hoc signature here means the wrong recipe ran. Read
    # whole, then matched, as above: a pipe into grep could let an ad-hoc signature through.
    info=$(codesign -dv "$app" 2>&1) || die "couldn't read the app's signature"
    if grep -q '^Signature=adhoc' <<<"$info"; then
        die "the app is signed ad-hoc, not with GITMATE_SIGN_ID"
    fi
    authority=$(grep -m1 '^Authority=' <<<"$info" || true)
    echo "make-app: signed by ${authority:-$sign_id}"
fi

if [ "$mode" = identity ] || [ "$mode" = adhoc-release ]; then
    zip=build/GitMate.zip
    rm -f "$zip"
    # ditto, not zip: it keeps the signature's extended attributes and the bundle's symlinks.
    ditto -c -k --keepParent "$app" "$zip" || die "can't make $zip"
    # The app as the user will unpack it: its signature must still verify.
    ditto -x -k "$zip" "$check/unzipped" || die "can't unpack $zip"
    codesign --verify --strict --deep "$check/unzipped/$name.app" || die "the app inside $zip doesn't verify"
    echo "make-app: built $zip (the app inside it verifies)"
fi
