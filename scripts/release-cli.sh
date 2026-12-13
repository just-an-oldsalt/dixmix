#!/usr/bin/env bash
#
# Build a signed, notarized dixmix CLI zip for GitHub Releases (peek/poke style).
#
# Usage:
#   ./scripts/release-cli.sh 0.2.0
#
# VERSION must match Sources/dixmix/Commands/Dixmix.swift and Info.plist.
#
# Env:
#   SIGN_ID                  Developer ID Application identity (required)
#   DIXMIX_NOTARY_PROFILE    notarytool keychain profile (default: dixmix-notary)
#   DIXMIX_SKIP_NOTARIZE     set to 1 to build+sign only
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
BIN="$BUILD/dixmix"
ZIP="$ARTIFACTS/dixmix-${VERSION}-macos-$(uname -m).zip"

step() { printf "\n\033[1;36m▶ %s\033[0m\n" "$*"; }
fail() { printf "\033[1;31m✗ %s\033[0m\n" "$*" >&2; exit 1; }

step "Preflight"
preflight_signing
if [[ "${DIXMIX_SKIP_NOTARIZE:-}" != "1" ]]; then
  preflight_notary
fi

step "swift build -c release"
cd "$DIXMIX_ROOT"
swift build -c release
mkdir -p "$ARTIFACTS"
cp ".build/release/dixmix" "$BIN"
chmod +x "$BIN"

step "codesign (Hardened Runtime)"
codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$BIN"
codesign --verify --strict --verbose=2 "$BIN"
codesign --display --verbose=4 "$BIN" 2>&1 | grep -q '(runtime)' \
  || fail "binary missing Hardened Runtime flag"

step "zip → $ZIP"
rm -f "$ZIP"
(cd "$BUILD" && zip -q -j "$(basename "$ZIP")" dixmix)
shasum -a 256 "$ZIP" | tee "$ARTIFACTS/SHA256SUMS"

if [[ "${DIXMIX_SKIP_NOTARIZE:-}" != "1" ]]; then
  step "notarize zip"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  step "staple binary"
  xcrun stapler staple "$BIN"
  step "Gatekeeper"
  spctl -a -vvv --type execute "$BIN" || true
fi

echo "$VERSION" >"$ARTIFACTS/.release-version"
echo "$ZIP" >"$ARTIFACTS/.release-zip"

step "Artifacts ready"
ls -la "$BIN" "$ZIP"
cat <<EOF

Publish (after commit + tag v${VERSION} are pushed):

  ./scripts/deploy-release.sh ${VERSION}

Or manually:

  gh release create v${VERSION} "${ZIP}" \\
    --repo ${GITHUB_REPO} \\
    --title "dixmix v${VERSION}" \\
    --notes "macOS CLI — see README.md and AGENTS.md"
EOF