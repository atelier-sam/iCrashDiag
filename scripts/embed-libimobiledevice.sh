#!/bin/bash
# Embeds the libimobiledevice command-line tools (and every non-system dylib they need)
# inside an iCrashDiag.app bundle, so USB extraction works on a Mac without Homebrew.
#
# Layout produced:
#   Contents/Helpers/<tool>                  executables, rpath = @executable_path/../Frameworks
#   Contents/Frameworks/<lib>.dylib          install id = @rpath/<lib>.dylib, rpath = @loader_path
#   Contents/Resources/ThirdPartyLicenses/   upstream license files (LGPL/GPL/Apache) + NOTICE
#
# WHY install_name_tool instead of DYLD_LIBRARY_PATH: DYLD_* variables are stripped for
# hardened / SIP-protected launches and would leak into every child process. Rewritten
# load commands make each helper self-contained.
#
# Source of the binaries: the build machine's Homebrew (brew install libimobiledevice).
# The script FAILS LOUDLY when a tool or library is missing: shipping an app whose USB
# feature silently does not work is exactly the bug this script exists to prevent.
#
# Usage: scripts/embed-libimobiledevice.sh path/to/iCrashDiag.app
set -euo pipefail

BUNDLE="${1:?usage: $0 path/to/App.app}"
[ -d "$BUNDLE/Contents" ] || { echo "error: $BUNDLE is not an app bundle" >&2; exit 1; }

# Tools the app invokes (see ExternalTool.requiredTools + USBDeviceService).
# idevicepair: lets the app (re)trigger the "Trust this computer" handshake.
# idevicediagnostics: battery / IORegistry data (gas gauge, cycle count, temperature).
# No idevicescreenshot: it needs a developer disk image (dead on iOS 17+); the live screen goes
# through AVFoundation, the road QuickTime takes (Services/ScreenMirror.swift).
TOOLS=(idevice_id ideviceinfo idevicecrashreport idevicepair idevicediagnostics)

BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
[ -n "$BREW_PREFIX" ] || { echo "error: Homebrew not found — run: brew install libimobiledevice" >&2; exit 1; }

HELPERS="$BUNDLE/Contents/Helpers"
FRAMEWORKS="$BUNDLE/Contents/Frameworks"
LICENSES="$BUNDLE/Contents/Resources/ThirdPartyLicenses"
rm -rf "$HELPERS" "$FRAMEWORKS" "$LICENSES"
mkdir -p "$HELPERS" "$FRAMEWORKS" "$LICENSES"

# True when a load-command path points outside the OS (i.e. must be embedded).
is_external() {
    case "$1" in
        /usr/lib/*|/System/*|@rpath/*|@loader_path/*|@executable_path/*) return 1 ;;
        *) return 0 ;;
    esac
}

# Non-system dependencies of a Mach-O file (skips the first line = the file itself / its id).
external_deps() {
    otool -L "$1" | tail -n +2 | awk '{print $1}' | while read -r dep; do
        if is_external "$dep"; then echo "$dep"; fi
    done
}

# ---- 1. Copy the tools ------------------------------------------------------
for tool in "${TOOLS[@]}"; do
    src="$BREW_PREFIX/bin/$tool"
    [ -x "$src" ] || { echo "error: $src missing — run: brew install libimobiledevice" >&2; exit 1; }
    cp -L "$src" "$HELPERS/$tool"
    chmod 755 "$HELPERS/$tool"
done

# ---- 2. Copy the transitive closure of external dylibs ----------------------
# Breadth-first over the dependency graph; dylibs are keyed by basename
# (Homebrew exposes the same file under opt/ and Cellar/ paths).
queue=()
for tool in "${TOOLS[@]}"; do
    while read -r dep; do queue+=("$dep"); done < <(external_deps "$HELPERS/$tool")
done
while [ ${#queue[@]} -gt 0 ]; do
    dep="${queue[0]}"; queue=("${queue[@]:1}")
    name="$(basename "$dep")"
    [ -f "$FRAMEWORKS/$name" ] && continue
    [ -f "$dep" ] || { echo "error: dependency $dep not found" >&2; exit 1; }
    cp -L "$dep" "$FRAMEWORKS/$name"
    chmod 644 "$FRAMEWORKS/$name"
    while read -r sub; do queue+=("$sub"); done < <(external_deps "$FRAMEWORKS/$name")
done

# ---- 3. Rewrite load commands -----------------------------------------------
rewrite_refs() {
    local file="$1"
    while read -r dep; do
        install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$file" 2>/dev/null
    done < <(external_deps "$file")
}

for lib in "$FRAMEWORKS"/*.dylib; do
    install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null
    rewrite_refs "$lib"
    install_name_tool -add_rpath "@loader_path" "$lib" 2>/dev/null || true
done
for tool in "${TOOLS[@]}"; do
    rewrite_refs "$HELPERS/$tool"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$HELPERS/$tool" 2>/dev/null || true
done

# ---- 4. Verify: no absolute non-system path may survive ---------------------
leftover=0
for f in "$HELPERS"/* "$FRAMEWORKS"/*.dylib; do
    while read -r dep; do
        echo "error: $f still references $dep" >&2; leftover=1
    done < <(external_deps "$f")
done
[ "$leftover" -eq 0 ] || exit 1

# ---- 5. Re-sign (install_name_tool invalidates signatures; arm64 refuses unsigned code)
for f in "$FRAMEWORKS"/*.dylib "$HELPERS"/*; do
    codesign --force --sign - "$f" >/dev/null 2>&1
done

# ---- 6. Smoke test with an EMPTY environment (no PATH, no Homebrew lookup) -----
# `idevice_id -l` exits 0 with or without a device; a dyld failure would abort with 134.
if ! env -i "$HELPERS/idevice_id" -l >/dev/null 2>&1; then
    echo "error: embedded idevice_id does not run in an empty environment" >&2
    env -i "$HELPERS/idevice_id" -l >&2 || true
    exit 1
fi

# ---- 7. Licenses (LGPL-2.1 libraries, GPL-2.0 tools, Apache-2.0 OpenSSL) -------
for formula in libimobiledevice libimobiledevice-glue libusbmuxd libplist openssl@3; do
    prefix="$(brew --prefix "$formula" 2>/dev/null || true)"
    [ -d "$prefix" ] || continue
    version="$(basename "$(readlink -f "$prefix")")"
    for lic in COPYING COPYING.LESSER LICENSE LICENSE.txt; do
        [ -f "$prefix/$lic" ] && cp "$prefix/$lic" "$LICENSES/$formula-$version-$lic.txt"
    done
done
cat > "$LICENSES/NOTICE.txt" <<'EOF'
iCrashDiag embeds unmodified builds of the following open-source software, invoked as
separate programs (Contents/Helpers) and dynamically linked libraries (Contents/Frameworks):

  libimobiledevice, libimobiledevice-glue, libusbmuxd, libplist
    https://libimobiledevice.org — https://github.com/libimobiledevice
    Libraries: GNU LGPL v2.1 or later. Command-line tools: GNU GPL v2 or later.
  OpenSSL 3 — https://www.openssl.org — Apache License 2.0

The exact versions are in the file names next to this notice. Their complete source code
is available from the upstream repositories above; on request, the author of iCrashDiag
will provide a copy of the corresponding source. You may replace the embedded libraries
with your own builds (same file names in Contents/Frameworks).
EOF

echo "Embedded ${#TOOLS[@]} tools and $(ls "$FRAMEWORKS" | wc -l | tr -d ' ') libraries into $BUNDLE"
