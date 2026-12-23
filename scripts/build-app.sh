#!/usr/bin/env bash
# Builds dist/Luma.app (ad-hoc signed) and dist/Luma-<version>.zip.
# Usage: scripts/build-app.sh [version]   (default: latest git tag without the leading "v", else 0.0.0)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.0.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
APP="dist/Luma.app"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Luma"

rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Luma"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD" "$APP/Contents/Info.plist"

# Ad-hoc signature with the hardened runtime (blocks code injection such as DYLD_* variables and
# unsigned libraries). Set CODESIGN_IDENTITY to a Developer ID and notarize to drop the quarantine step.
codesign --force --options runtime --timestamp=none --sign "${CODESIGN_IDENTITY:--}" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" "dist/Luma-$VERSION.zip"
shasum -a 256 "dist/Luma-$VERSION.zip"
