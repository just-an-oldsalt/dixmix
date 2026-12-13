#!/usr/bin/env bash
#
# Push tag and upload release zip to GitHub. Run after release-cli.sh.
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

ZIP="$DIXMIX_ROOT/build/release/artifacts/dixmix-${VERSION}-macos-$(uname -m).zip"
if [[ -f "$DIXMIX_ROOT/build/release/artifacts/.release-zip" ]]; then
  ZIP="$(cat "$DIXMIX_ROOT/build/release/artifacts/.release-zip")"
fi
[[ -f "$ZIP" ]] || { echo "zip not found: $ZIP" >&2; exit 1; }

command -v gh >/dev/null || { echo "install gh: brew install gh" >&2; exit 1; }

git rev-parse "v${VERSION}" >/dev/null 2>&1 || {
  echo "local tag v${VERSION} missing — create with: git tag v${VERSION}" >&2
  exit 1
}

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
echo "Pushing $BRANCH and tag v${VERSION}…"
git push origin "HEAD:refs/heads/${BRANCH}"
git push origin "v${VERSION}"

PREV_TAG="$(git tag --sort=-version:refname | grep -v "^v${VERSION}$" | head -1 || true)"
if [[ -n "$PREV_TAG" ]]; then
  NOTES="$(git log "${PREV_TAG}..v${VERSION}" --pretty=format:'- %s' | head -30)"
else
  NOTES="CLI-only dixmix release."
fi
[[ -n "$NOTES" ]] || NOTES="See README.md"

gh release create "v${VERSION}" "$ZIP" \
  --repo "$GITHUB_REPO" \
  --title "dixmix v${VERSION}" \
  --notes "$NOTES" \
  --latest

echo "https://github.com/${GITHUB_REPO}/releases/tag/v${VERSION}"