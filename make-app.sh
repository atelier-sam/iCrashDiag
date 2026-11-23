#!/bin/bash
# Build iCrashDiag.app — packages the SwiftPM binary into a proper macOS .app bundle
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_CONFIG="${1:-debug}"
APP_NAME="iCrashDiag"
BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"

echo "==> Building ${APP_NAME} (${BUILD_CONFIG})..."
cd "${SCRIPT_DIR}"
swift build -c "${BUILD_CONFIG}" 2>&1
# WHY --show-bin-path: the output directory depends on the toolchain
# (.build/arm64-apple-macosx/<config> up to Swift 6.1, .build/out/Products/<Config> with Swift 6.4).
BIN_DIR="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)"
BINARY_PATH="${BIN_DIR}/${APP_NAME}"

echo "==> Creating .app bundle..."
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS"
mkdir -p "${BUNDLE}/Contents/Resources"

# Copy binary
cp "${BINARY_PATH}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"

# Copy Info.plist
cp "${SCRIPT_DIR}/iCrashDiag/Resources/Info.plist" "${BUNDLE}/Contents/Info.plist"

# Bake the source revision into the bundle (never into the repo's Info.plist): the proof of a
# delivery compares it with the tagged commit (scripts/livrer.sh --verifier). A build from a
# modified tree is marked "-dirty" so it can never pass for a delivered version.
REVISION="$(git -C "${SCRIPT_DIR}" rev-parse HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git -C "${SCRIPT_DIR}" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    REVISION="${REVISION}-dirty"
fi
/usr/libexec/PlistBuddy -c "Add :ICDGitRevision string ${REVISION}" "${BUNDLE}/Contents/Info.plist"

# Copy icon
cp "${SCRIPT_DIR}/iCrashDiag/Resources/AppIcon.icns" "${BUNDLE}/Contents/Resources/AppIcon.icns"

# Copy SwiftPM resource bundle into Contents/Resources/.
#
# Since Swift 6.4 the generated Bundle.module accessor looks in Bundle.main.resourceURL
# (= Contents/Resources) FIRST, so the old extra copy at the .app root is gone.
# That root copy made the bundle unsignable ("unsealed contents present in the bundle root"),
# which the former `codesign ... || true` silently hid: v1.3.1 shipped with a broken signature.
# The test `scripts/check-app-bundle.sh` asserts the module bundle is found from the .app.
KNOWLEDGE_BUNDLE="${BIN_DIR}/iCrashDiag_iCrashDiag.bundle"
[ -d "${KNOWLEDGE_BUNDLE}" ] || { echo "error: ${KNOWLEDGE_BUNDLE} missing" >&2; exit 1; }
cp -R "${KNOWLEDGE_BUNDLE}" "${BUNDLE}/Contents/Resources/"

# Copy localization files to Contents/Resources/ for Bundle.main lookup
for lproj in "${SCRIPT_DIR}/iCrashDiag/Resources/"*.lproj; do
    if [ -d "${lproj}" ]; then
        cp -R "${lproj}" "${BUNDLE}/Contents/Resources/"
    fi
done

# Embed libimobiledevice (USB extraction) — the app must not depend on the user's Homebrew.
echo "==> Embedding libimobiledevice..."
bash "${SCRIPT_DIR}/scripts/embed-libimobiledevice.sh" "${BUNDLE}"

# Helpers and dylibs were signed individually by the embed script; sign the bundle last
# (outer signature seals the nested code). A signing failure must stop the build.
echo "==> Signing ad-hoc..."
codesign --force --sign - "${BUNDLE}"
codesign --verify --deep --strict "${BUNDLE}"

echo "==> Checking bundle..."
bash "${SCRIPT_DIR}/scripts/check-app-bundle.sh" "${BUNDLE}"

echo ""
echo "Done! ${BUNDLE}"
echo "Run: open ${BUNDLE}"
