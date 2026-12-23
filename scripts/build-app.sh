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

# Signing. macOS ties permissions such as Accessibility to the signature, so every build is signed
# with the same "Luma Code Signing" certificate when it is available: locally from its own keychain
# (password in the login keychain), in CI from SIGNING_KEYCHAIN / SIGNING_KEYCHAIN_PASSWORD.
# Without it the build falls back to an ad-hoc signature (permissions reset on every build).
# The hardened runtime blocks code injection (DYLD_* variables, unsigned libraries).
KEYCHAIN="${SIGNING_KEYCHAIN:-$HOME/Library/Keychains/luma-signing.keychain-db}"
IDENTITY="${CODESIGN_IDENTITY:-}"
SIGN_ARGS=()
# codesign only finds an identity whose keychain is on the user search list, so the signing
# keychain is added for the duration of the build and the original list is restored on exit.
read_search_list() {
  local line
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line#\"}"; line="${line%\"}"
    [[ -n "$line" ]] && printf '%s\n' "$line"
  done < <(security list-keychains -d user)
}
if [[ -z "$IDENTITY" && -f "$KEYCHAIN" ]]; then
  PASS="${SIGNING_KEYCHAIN_PASSWORD:-$(security find-generic-password -s luma-signing-keychain -w 2>/dev/null || true)}"
  [[ -n "$PASS" ]] && security unlock-keychain -p "$PASS" "$KEYCHAIN"
  SAVED_SEARCH_LIST=()
  while IFS= read -r line; do SAVED_SEARCH_LIST+=("$line"); done < <(read_search_list)
  trap 'security list-keychains -d user -s "${SAVED_SEARCH_LIST[@]}"' EXIT
  security list-keychains -d user -s "${SAVED_SEARCH_LIST[@]}" "$KEYCHAIN"
  IDENTITY="Luma Code Signing"
  SIGN_ARGS=(--keychain "$KEYCHAIN")
fi
if [[ -n "${REQUIRE_SIGNING_IDENTITY:-}" && -z "$IDENTITY" ]]; then
  echo "error: no signing identity available" >&2
  exit 1
fi
codesign --force --options runtime --timestamp=none ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "signed by: ${IDENTITY:-ad-hoc}"

ditto -c -k --keepParent "$APP" "dist/Luma-$VERSION.zip"
shasum -a 256 "dist/Luma-$VERSION.zip"
