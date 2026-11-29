#!/usr/bin/env bash
# Exploit tests for tools/lint.sh: plists written so that grep and a plist parser would read
# different keys, and the App Transport Security exceptions. The lint must reject each one.
#
# Usage: tools/test-lint-hardening.sh [path to lint.sh]   (default: tools/lint.sh in this repo)
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
lint=${1:-$repo/tools/lint.sh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

plist() { # $1 = the <dict> body
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n%s\n</dict>\n</plist>\n' "$1"
}
info='<key>CFBundleIdentifier</key><string>@BUNDLE_ID@</string>
<key>CFBundleExecutable</key><string>GitMate</string>'

expect_reject() { # name, Info.plist body
    local root=$work/root
    rm -rf "$root"
    mkdir -p "$root/Resources"
    plist "$2" >"$root/Resources/Info.plist"
    if "$lint" "$root" >/dev/null 2>&1; then
        echo "FAIL: $1 (the lint passed)"
        failures=$((failures + 1))
    else
        echo "ok:   $1"
    fi
}

expect_reject "a forbidden key in CDATA" "$info
<key><![CDATA[CFBundleURLTypes]]></key><array/>"
expect_reject "a forbidden key with whitespace in the key tag" "$info
<key >LSUIElement</key ><true/>"

[ "$failures" -eq 0 ] || { echo "$failures case(s) failed"; exit 1; }
