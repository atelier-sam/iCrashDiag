#!/bin/bash
# Post-build gate for iCrashDiag.app — run by make-app.sh, can be run on any built bundle.
# Each check guards a bug that actually shipped:
#   - USB "library not installed" although it was (tools looked up through the Finder PATH)
#   - v1.3.1 shipped with a broken signature (codesign failure hidden by `|| true`)
#   - resource bundle copied at the .app root (unsealed content)
#
# Usage: scripts/check-app-bundle.sh path/to/iCrashDiag.app
set -euo pipefail

APP="${1:?usage: $0 path/to/iCrashDiag.app}"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok()   { echo "  ok  $*"; }

C="$APP/Contents"
[ -x "$C/MacOS/iCrashDiag" ] || fail "main executable missing"
ok "main executable"

# Flat layout (SwiftPM ≤ 6.1) or a real bundle with Contents/Resources (swift-build, Swift 6.4).
RB="$C/Resources/iCrashDiag_iCrashDiag.bundle"
[ -f "$RB/knowledge/panic-patterns.json" ] || [ -f "$RB/Contents/Resources/knowledge/panic-patterns.json" ] \
    || fail "resource bundle (knowledge base) missing from Contents/Resources"
[ ! -e "$APP/iCrashDiag_iCrashDiag.bundle" ] || fail "resource bundle at the .app root (breaks the signature)"
ok "resource bundle in Contents/Resources only"

for tool in idevice_id ideviceinfo idevicecrashreport idevicepair idevicediagnostics; do
    [ -x "$C/Helpers/$tool" ] || fail "embedded tool $tool missing"
    if otool -L "$C/Helpers/$tool" | tail -n +2 | grep -qE "/opt/homebrew|/usr/local|/opt/local"; then
        fail "$tool still links a package-manager path"
    fi
done
ok "embedded libimobiledevice tools, no Homebrew path in load commands"

for lib in "$C"/Frameworks/*.dylib; do
    if otool -L "$lib" | tail -n +2 | grep -qE "/opt/homebrew|/usr/local|/opt/local"; then
        fail "$(basename "$lib") still links a package-manager path"
    fi
done
ok "embedded dylibs self-contained"

# Empty environment = what a Finder launch looks like (no Homebrew in PATH, no DYLD_*).
env -i "$C/Helpers/idevice_id" -l >/dev/null 2>&1 || fail "embedded idevice_id cannot run in an empty environment"
env -i "$C/Helpers/idevicecrashreport" --help >/dev/null 2>&1 || fail "embedded idevicecrashreport cannot run"
ok "embedded tools run in an empty environment"

# The live screen asks for the camera: without this key, macOS KILLS the app at the request.
/usr/libexec/PlistBuddy -c 'Print NSCameraUsageDescription' "$C/Info.plist" >/dev/null 2>&1 \
    || fail "NSCameraUsageDescription missing from Info.plist (the live screen would crash the app)"
[ -f "$C/Resources/fr.lproj/InfoPlist.strings" ] || fail "fr.lproj/InfoPlist.strings missing (camera dialog in English)"
ok "camera usage description, French included"

codesign --verify --deep --strict "$APP" 2>&1 || fail "code signature invalid"
ok "code signature valid (strict)"

v_plist="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$C/Info.plist")"
# Notes live in ChangelogGenere.swift (generated, ≥ 1.4.0) and ChangelogHistorique.swift (frozen).
models="$(dirname "$0")/../iCrashDiag/Models"
grep -q "version: \"$v_plist\"" "$models/ChangelogGenere.swift" "$models/ChangelogHistorique.swift" \
    || fail "Info.plist version $v_plist has no entry in ChangelogGenere.swift / ChangelogHistorique.swift"
ok "version $v_plist has a changelog entry"

echo "All bundle checks passed: $APP"
