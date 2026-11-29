#!/usr/bin/env bash
# The project's policy checks. `just lint` runs this, then swift format.
#
#   1. The core and its tests import no Apple-only module, so they build on Linux.
#   2. The app has no entitlements: no .entitlements file in Resources/. make-app.sh signs with
#      none and checks the signed app again.
#   3. Info.plist holds only the keys on the list below: no URL schemes, scripting or App
#      Transport Security exceptions; one document type, for folders dropped on the Dock icon;
#      and only the purpose strings for the folders and volumes repos live in.
#   4. GitMateApp uses no @State: it is a macro the Command Line Tools can't expand.
#
# Info.plist is read with grep, so it must stay simple: every key written as <key>Name</key>
# on one line, with no CDATA. Anything else fails, rather than risk a key a plist parser would
# see and grep wouldn't.
#
# Usage: tools/lint.sh [repo root]   (the root defaults to this script's repo; the tests pass another)
set -euo pipefail

root=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
failures=0
fail() {
    echo "lint: $*" >&2
    failures=$((failures + 1))
}

# 1. Apple-only modules in the core. Matches attributed and scoped imports too, such as
# `@preconcurrency import AppKit` and `import struct SwiftUI.Color`. Darwin is allowed:
# the core may import it, behind `#if canImport(Darwin)`, for the POSIX calls Glibc has on Linux.
apple_only='AppKit|Cocoa|Carbon|SwiftUI|IOKit|EventKit|Security|UserNotifications|ServiceManagement'
apple_only+='|os|Combine|CryptoKit|ImageIO|UniformTypeIdentifiers|Network|ObjectiveC'
import_pattern="^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|let|var)[[:space:]]+)?($apple_only)([[:space:].]|\$)"
for dir in Sources/GitMateCore Tests/GitMateCoreTests; do
    [ -d "$root/$dir" ] || continue
    while IFS= read -r hit; do
        fail "${hit#"$root"/}: the core must build on Linux, so it can't import a module only Apple's platforms have. Put this behind a port in GitMateApp."
    done < <(grep -rnE --include='*.swift' "$import_pattern" "$root/$dir" || true)
done

# 2. No entitlements. The hardened runtime with none is all GitMate needs: it runs git and
# opens Terminal through NSWorkspace, neither of which needs one. A new entitlement is a reviewed
# change to this check and to make-app.sh.
while IFS= read -r file; do
    fail "${file#"$root"/}: GitMate has no entitlements. Adding one is a reviewed change to tools/lint.sh and tools/make-app.sh."
done < <(find "$root/Resources" -name '*.entitlements' 2>/dev/null || true)

# Checks that a plist is simple enough to read with grep (see the top of this file).
# Returns 1, after saying why, if it isn't.
plist_is_simple() {
    local file=$1 name=${1#"$root"/} simple=0
    if grep -q 'CDATA' "$file"; then
        fail "$name: CDATA isn't allowed in our plists"
        simple=1
    fi
    local tags plain
    tags=$(grep -o '<key' "$file" | wc -l)
    plain=$(grep -oE '<key>[A-Za-z0-9._-]+</key>' "$file" | wc -l)
    if [ "$tags" -ne "$plain" ]; then
        fail "$name: write every key as <key>Name</key> on one line, with letters, digits, dots, dashes and underscores only"
        simple=1
    fi
    return "$simple"
}

# Prints the key names of a simple plist, one per line, sorted.
plist_keys() {
    grep -oE '<key>[A-Za-z0-9._-]+</key>' "$1" | sed -E 's|</?key>||g' | sort -u
}

# 3. Info.plist: only these keys. A new key goes in this list after a review. LSUIElement isn't
# on it: GitMate is a normal app, with a Dock icon.
info_allowed='CFBundleIdentifier CFBundleName CFBundleDisplayName CFBundleExecutable CFBundleIconFile
CFBundlePackageType CFBundleInfoDictionaryVersion CFBundleShortVersionString CFBundleVersion
LSMinimumSystemVersion NSPrincipalClass'
# The purpose strings macOS shows when GitMate first reads a repo in one of these places. Each is
# optional; no other usage string is allowed.
usage_allowed='NSDocumentsFolderUsageDescription NSDesktopFolderUsageDescription
NSDownloadsFolderUsageDescription NSRemovableVolumesUsageDescription NSNetworkVolumesUsageDescription'
# Keys that let other apps open or script GitMate, say why they fail.
inbound_keys='CFBundleURLTypes UTExportedTypeDeclarations UTImportedTypeDeclarations
NSAppleScriptEnabled OSAScriptingDefinition NSServices NSUserActivityTypes'
# The one document type allowed, so folders can be dropped on the Dock icon: folders only, as a
# viewer, never the default app for them. It is compared with all whitespace removed, so it must
# be exactly this, in this order.
folder_document_type='<key>CFBundleDocumentTypes</key>
<array>
    <dict>
        <key>CFBundleTypeName</key>
        <string>Folder</string>
        <key>CFBundleTypeRole</key>
        <string>Viewer</string>
        <key>LSHandlerRank</key>
        <string>None</string>
        <key>LSItemContentTypes</key>
        <array>
            <string>public.folder</string>
        </array>
    </dict>
</array>'

info_plist=$root/Resources/Info.plist
if [ ! -f "$info_plist" ]; then
    fail "Resources/Info.plist is missing"
elif plist_is_simple "$info_plist"; then
    # Take the allowed document type out first, so its inner keys aren't checked one by one.
    # A CFBundleDocumentTypes still there afterwards has another shape.
    compact=$(tr -d '[:space:]' <"$info_plist")
    compact=${compact/"$(tr -d '[:space:]' <<<"$folder_document_type")"/}
    for key in $(plist_keys <(printf '%s\n' "$compact")); do
        if [ "$key" = CFBundleDocumentTypes ]; then
            fail "Resources/Info.plist: CFBundleDocumentTypes may only be, exactly:"$'\n'"$folder_document_type"
        elif grep -qwF "$key" <<<"$inbound_keys"; then
            fail "Resources/Info.plist has $key, which opens GitMate to other apps"
        elif [[ "$key" == NS*UsageDescription ]]; then
            grep -qwF "$key" <<<"$usage_allowed" ||
                fail "Resources/Info.plist has $key: the only usage strings allowed are"$'\n'"$usage_allowed"
        elif ! grep -qwF "$key" <<<"$info_allowed"; then
            fail "Resources/Info.plist has $key, which isn't on the lint's list of allowed keys. Add it to tools/lint.sh after a review."
        fi
    done
fi

# 4. No @State in the app. In the new macOS SDK it is a macro, and the Command Line Tools
# don't ship SwiftUI's macro plugin, so it can't compile without Xcode. Use
# State(initialValue:) instead. Comment lines are fine.
while IFS= read -r hit; do
    where=$(printf "%s" "${hit#"$root"/}" | cut -d: -f1,2)
    fail "$where: the Command Line Tools have no SwiftUI macro plugin: use State(initialValue:)"
done < <(grep -rnE --include='*.swift' '@State([^A-Za-z0-9_]|$)' "$root/Sources/GitMateApp" 2>/dev/null |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)

if [ "$failures" -gt 0 ]; then
    echo "lint: $failures problem(s)" >&2
    exit 1
fi
echo "lint: policy checks passed"
