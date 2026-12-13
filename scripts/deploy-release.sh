#!/usr/bin/env bash
#
# Upload release DMG to GitHub. Run after release-cli.sh.
#
# Usage:
#   ./scripts/deploy-release.sh [VERSION]
#
set -euo pipefail

source "$(dirname "$0")/lib/common.sh"

require_repo_root

if [[ -n "${1:-}" ]]; then
  VERSION="$1"
else
  [[ -f "$DIXMIX_ROOT/build/release/artifacts/.release-version" ]] || {
    echo "pass VERSION or run release-cli.sh first" >&2
    exit 1
  }
  VERSION="$(cat "$DIXMIX_ROOT/build/release/artifacts/.release-version")"
fi

DMG="$DIXMIX_ROOT/build/release/artifacts/dixmix-${VERSION}-macos-$(uname -m).dmg"
if [[ -f "$DIXMIX_ROOT/build/release/artifacts/.release-dmg" ]]; then
  DMG="$(cat "$DIXMIX_ROOT/build/release/artifacts/.release-dmg")"
fi
[[ -f "$DMG" ]] || { echo "DMG not found: $DMG" >&2; exit 1; }

command -v gh >/dev/null || { echo "install gh: brew install gh" >&2; exit 1; }

git rev-parse "v${VERSION}" >/dev/null 2>&1 || {
  echo "local tag v${VERSION} missing — create with: git tag v${VERSION}" >&2
  exit 1
}

PREV_TAG="$(git tag --sort=-version:refname | grep -v "^v${VERSION}$" | head -1 || true)"
if [[ -n "$PREV_TAG" ]]; then
  NOTES="$(git log "${PREV_TAG}..v${VERSION}" --pretty=format:'- %s' | head -30)"
else
  NOTES="CLI-only dixmix release."
fi
[[ -n "$NOTES" ]] || NOTES="See README.md"

if gh release view "v${VERSION}" --repo "$GITHUB_REPO" >/dev/null 2>&1; then
  echo "Release v${VERSION} exists — uploading DMG"
  gh release upload "v${VERSION}" "$DMG" --repo "$GITHUB_REPO" --clobber
else
  gh release create "v${VERSION}" "$DMG" \
    --repo "$GITHUB_REPO" \
    --title "dixmix v${VERSION}" \
    --notes "$NOTES" \
    --latest
fi

echo "https://github.com/${GITHUB_REPO}/releases/tag/v${VERSION}"