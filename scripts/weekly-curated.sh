#!/bin/zsh
#
# The Friday pipeline, with a model doing the choosing.
#
#   dixmix candidates  →  claude -p  →  dixmix build --selection
#
# dixmix reads the library and the catalogue and writes the playlists; the model
# decides which tracks go on them. Everything the model touches is a plain JSON
# file in $WORK, kept after the run so a bad week can be inspected or replayed.
#
# Falls back to the deterministic builder (`dixmix weekly`) if the model step
# fails for any reason — an unattended job that writes nothing is worse than one
# that writes rule-based playlists, and the fallback is exactly what ran before.
#
# Usage:  weekly-curated.sh [--dry-run]

set -uo pipefail

DIXMIX="${DIXMIX_BIN:-$HOME/bin/dixmix}"
PREFIX="${DIXMIX_PLAYLIST_PREFIX:-dix-mix}"
WORK="${DIXMIX_WORK_DIR:-$HOME/music-curator/runs}"
PROMPT="${DIXMIX_PROMPT:-${0:A:h}/curate-prompt.md}"
MODEL="${DIXMIX_MODEL:-claude-opus-5}"
DRY_RUN=""
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN="--dry-run"

STAMP="$(date -u +%Y-%m-%dT%H-%M-%SZ)"
RUN="$WORK/$STAMP"
mkdir -p "$RUN"

log() { print -r -- "[$(date -u +%H:%M:%S)] $*" >&2 }

fallback() {
  log "!! $1 — falling back to the deterministic builder"
  "$DIXMIX" weekly --json --playlist-prefix "$PREFIX" $DRY_RUN
  exit $?
}

# 1. Build the menu. Reads the library and hits the catalogue; no writes.
log "collecting candidates → $RUN/candidates.json"
if ! "$DIXMIX" candidates --json > "$RUN/candidates.json" 2> "$RUN/candidates.err"; then
  cat "$RUN/candidates.err" >&2
  fallback "candidates failed"
fi
log "menu: $(jq -r '[.mixes[] | "\(.mix) \(.distinct_artists) artists"] | join(" | ")' "$RUN/candidates.json")"

# 2. Curate. Prompt and menu both go in on stdin so the model needs no tools and
#    no filesystem access; --output-format json wraps the reply so a non-zero
#    exit or an error reply is detectable rather than silently empty.
log "curating with $MODEL"
cat "$PROMPT" "$RUN/candidates.json" > "$RUN/prompt.txt"
if ! claude -p --model "$MODEL" --output-format json \
      --disallowed-tools Bash Edit Write Read WebFetch WebSearch Task \
      < "$RUN/prompt.txt" > "$RUN/claude.json" 2> "$RUN/claude.err"; then
  cat "$RUN/claude.err" >&2
  fallback "claude invocation failed"
fi

# `.result` is the reply text. Strip markdown fences if the model added them
# anyway, then require that what is left actually parses as the expected shape.
jq -r '.result // empty' "$RUN/claude.json" \
  | sed -e '/^[[:space:]]*```/d' > "$RUN/selection.json"

if ! jq -e '.mixes | type == "array" and length > 0' "$RUN/selection.json" > /dev/null 2>&1; then
  log "model reply was not a usable selection; first 400 bytes:"
  head -c 400 "$RUN/selection.json" >&2; print >&2
  fallback "unusable model reply"
fi

log "selection: $(jq -r '[.mixes[] | "\(.mix) \(.tracks | length)"] | join(" | ")' "$RUN/selection.json")"

# A quick sanity check on the thing that prompted all this. Advisory only — the
# builder will write whatever it is given, and a warning in the log is more
# useful than refusing to run.
jq -r '
  .mixes[] |
  . as $m |
  ([.tracks[].artist | ascii_downcase | split(" & ")[0] | split(", ")[0]]
   | group_by(.) | map({a: .[0], n: length}) | map(select(.n > 2))) as $over |
  if ($over | length) > 0
  then "   warn: \($m.mix) — \($over | map("\(.a) ×\(.n)") | join(", "))"
  else empty end
' "$RUN/selection.json" >&2

# 3. Write the playlists. Resolves names to catalogue ids, removes the previous
#    same-name playlists, writes the ordered list.
log "building playlists (prefix '$PREFIX')${DRY_RUN:+ [dry run]}"
"$DIXMIX" build --selection "$RUN/selection.json" \
  --playlist-prefix "$PREFIX" --json $DRY_RUN | tee "$RUN/build.json"
STATUS=$?

if [[ $STATUS -ne 0 ]]; then
  fallback "build --selection failed"
fi
log "done — artifacts in $RUN"
exit 0
