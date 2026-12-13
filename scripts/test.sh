#!/usr/bin/env bash
# Local feedback loop: compile + unit tests (+ optional CLI smoke).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> ensure BundledMusicKit stub"
"$ROOT/scripts/restore-bundled-musickit-stub.sh" >/dev/null

echo "==> swift build -c release"
swift build -c release

echo "==> swift test"
swift test

echo "==> CLI smoke"
BIN="$ROOT/.build/release/dixmix"
"$BIN" --version
"$BIN" library --help >/dev/null
"$BIN" search --help >/dev/null
"$BIN" playlist --help >/dev/null

echo "==> credential smoke (stub build → credentials_missing without env)"
out="$(env -i HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin" "$BIN" search "x" --json 2>/dev/null || true)"
echo "$out" | grep -q '"credentials_missing"' || {
  echo "expected credentials_missing from search without DIXMIX_* or bundled key" >&2
  echo "$out" >&2
  exit 1
}

echo "OK"