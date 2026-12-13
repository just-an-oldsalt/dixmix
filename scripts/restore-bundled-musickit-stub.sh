#!/usr/bin/env bash
# Reset BundledMusicKit.swift to the non-release stub (safe to commit).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMPLATE="$ROOT/scripts/templates/BundledMusicKit.swift.template"
OUT="$ROOT/Sources/DixmixLib/MusicAPI/BundledMusicKit.swift"

cp "$TEMPLATE" "$OUT"
echo "Restored $OUT from template (no embedded key)."