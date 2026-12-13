#!/usr/bin/env bash
#
# Build a signed, notarized dixmix CLI DMG for GitHub Releases (poke/peek style).
#
# Usage:
#   ./scripts/release-cli.sh 0.2.0
#
# VERSION must match Sources/dixmix/Commands/Dixmix.swift and Info.plist.
#
# Env:
#   SIGN_ID                  Developer ID Application identity (required)
#   DIXMIX_NOTARY_PROFILE    notarytool keychain profile (default: dixmix-notary)
#   DIXMIX_SKIP_NOTARIZE     set to 1 to build+sign only (no DMG notarization)
#
set -euo pipefail

source "$(dirname "$0")/lib/common.sh"

if [[ $# -lt 1 ]]; then
  echo "usage: $0 VERSION   example: $0 0.2.0" >&2
  exit 1
fi
VERSION="$(resolve_version "$1")"
require_repo_root
require_version_match "$VERSION"

: "${SIGN_ID:?set SIGN_ID to your Developer ID Application identity}"

BUILD="$DIXMIX_ROOT/build/release"
ARTIFACTS="$BUILD/artifacts"
STAGE="$BUILD/dmg-stage"
BIN="$BUILD/dixmix"
DMG="$ARTIFACTS/dixmix-${VERSION}-macos-$(uname -m).dmg"

step() { printf "\n\033[1;36m▶ %s\033[0m\n" "$*"; }
fail() { printf "\033[1;31m✗ %s\033[0m\n" "$*" >&2; exit 1; }

step "Preflight"
preflight_signing
if [[ "${DIXMIX_SKIP_NOTARIZE:-}" != "1" ]]; then
  preflight_notary
fi

step "Embed MusicKit credentials (maintainer key → binary)"
"$DIXMIX_ROOT/scripts/generate-bundled-musickit.sh"
trap '"$DIXMIX_ROOT/scripts/restore-bundled-musickit-stub.sh"' EXIT

step "swift build -c release"
cd "$DIXMIX_ROOT"
swift build -c release
mkdir -p "$ARTIFACTS"
cp ".build/release/dixmix" "$BIN"
chmod +x "$BIN"

step "codesign (Hardened Runtime)"
codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$BIN"
codesign --verify --strict --verbose=2 "$BIN"
cs_info="$(codesign --display --verbose=4 "$BIN" 2>&1)" || fail "codesign --display failed"
grep -q 'runtime' <<<"$cs_info" || fail "binary missing Hardened Runtime flag"

step "DMG → $DMG"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp "$BIN" "$STAGE/dixmix"
hdiutil create -volname "dixmix ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --sign "$SIGN_ID" --timestamp "$DMG"
shasum -a 256 "$DMG" | tee "$ARTIFACTS/SHA256SUMS"

if [[ "${DIXMIX_SKIP_NOTARIZE:-}" != "1" ]]; then
  step "notarize DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  step "staple DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG" || true
fi

echo "$VERSION" >"$ARTIFACTS/.release-version"
echo "$DMG" >"$ARTIFACTS/.release-dmg"

step "Artifacts ready"
ls -la "$BIN" "$DMG"
cat <<EOF

Publish (after tag v${VERSION} is on GitHub):

  ./scripts/deploy-release.sh ${VERSION}

Or manually:

  gh release create v${VERSION} "${DMG}" \\
    --repo ${GITHUB_REPO} \\
    --title "dixmix v${VERSION}" \\
    --notes "macOS CLI — see README.md and AGENTS.md"
EOF