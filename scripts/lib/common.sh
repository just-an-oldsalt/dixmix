#!/usr/bin/env bash
# Shared helpers for dixmix release scripts. Source from scripts/*.
set -euo pipefail

DIXMIX_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DIXMIX_CLI_VERSION_FILE="$DIXMIX_ROOT/Sources/DixmixLib/Commands/Dixmix.swift"
DIXMIX_INFO_PLIST="$DIXMIX_ROOT/Info.plist"
GITHUB_REPO="${DIXMIX_GITHUB_REPO:-just-an-oldsalt/dixmix}"

NOTARY_PROFILE="${DIXMIX_NOTARY_PROFILE:-dixmix-notary}"

require_repo_root() {
  [[ -f "$DIXMIX_ROOT/Package.swift" ]] || {
    echo "run from the dixmix repository" >&2
    exit 1
  }
}

cli_version() {
  grep -m1 'version:' "$DIXMIX_CLI_VERSION_FILE" | sed 's/.*"\(.*\)".*/\1/'
}

info_plist_version() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DIXMIX_INFO_PLIST"
}

require_version_match() {
  local want="$1"
  local cli info
  cli="$(cli_version)"
  info="$(info_plist_version)"
  [[ "$want" == "$cli" ]] || {
    echo "version mismatch: arg=$want Dixmix.swift=$cli" >&2
    exit 1
  }
  [[ "$want" == "$info" ]] || {
    echo "version mismatch: arg=$want Info.plist=$info" >&2
    exit 1
  }
}

resolve_version() {
  local requested="${1:-}"
  if [[ -z "$requested" ]]; then
    cli_version
    return
  fi
  if ! [[ "$requested" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "version must be semver (e.g. 0.2.0)" >&2
    exit 1
  fi
  echo "$requested"
}

require_clean_tree() {
  if ! git diff-index --quiet HEAD --; then
    echo "uncommitted changes:" >&2
    git status --short >&2
    exit 1
  fi
}

preflight_signing() {
  security find-identity -v | grep -q 'Developer ID Application:' || {
    echo "no Developer ID Application certificate in keychain" >&2
    exit 1
  }
}

preflight_notary() {
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 || {
    echo "notarytool profile '$NOTARY_PROFILE' missing — see RELEASING.md" >&2
    exit 1
  }
}