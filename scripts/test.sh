#!/usr/bin/env bash
# Local feedback loop: compile + unit tests (+ optional CLI smoke).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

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

echo "OK"