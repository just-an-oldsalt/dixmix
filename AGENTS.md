# dixmix — notes for AI agents

dixmix is a **local macOS CLI**. Your runtime executes shell commands on the user's Mac (Grok Bot “on this computer”, Claude Code, scripts, etc.). You do not embed MusicKit yourself — you call `dixmix` with **`--json`** and parse stdout.

## Binary

- Release: install from GitHub Releases, or `swift build -c release` → `.build/release/dixmix`
- Credentials: `DIXMIX_TEAM_ID`, `DIXMIX_KEY_ID`, `DIXMIX_KEY_PATH` (see README)

Run `./scripts/test.sh` after changing Swift code.

## JSON contract

- Pass **`--json`** on every invocation you automate.
- **Stdout:** one JSON document (success) or `{ "error": { "code", "message" } }` (failure).
- **Stderr:** progress and human messages — ignore for parsing.
- **Exit code:** `0` ok, non-zero on error.

## Commands

### `dixmix library [--summary] --json`

Reads the local Music library via iTunesLibrary. Without `--summary`, includes the full track list. With `--summary`, only totals and taste profile (top genres/artists).

Use this to answer “what does the user play?”, “what genres?”, “what's lightly played?”.

### `dixmix search <term> [--limit N] --json`

Catalogue search (developer token only). Returns song and artist hits with **catalogue IDs** — use those IDs for playlist and library writes.

### `dixmix playlist … --json`

| Subcommand | Purpose |
|------------|---------|
| `list` | Library playlists (name + id) |
| `create --name X [--description D] [--song-ids a,b,c]` | New playlist |
| `set-tracks --name X --song-ids a,b,c` | Replace: delete same-named playlists, create fresh (idempotent refresh) |
| `set-tracks … --dry-run` | Plan only |
| `delete --name X --confirm` | Delete all user playlists with exact name (Music.app) |
| `add-to-library --song-ids a,b,c` | Add catalogue songs to the user's library |

Writes need a **Music user token** (signed-in Apple Music on this Mac) and Automation permission for Music when deleting/creating playlists.

## Suggested agent loop

1. `dixmix library --summary --json` — context on taste and library size.
2. `dixmix search "…" --json` — resolve `catalog_id` values for specific songs.
3. `dixmix playlist list --json` — see existing playlists before creating duplicates.
4. `dixmix playlist create` or `set-tracks` — apply the user's request.
5. Optionally `add-to-library` for songs they asked to save but not playlist.

Confirm destructive steps (`delete --confirm`, replacing a playlist) with the user unless they already asked explicitly.

## Errors you may see

| `code` | Meaning |
|--------|---------|
| `credentials_missing` | Set MusicKit env vars |
| `confirm_required` | Playlist delete needs `--confirm` |
| `no_tracks` | Empty `--song-ids` |
| `music_unavailable` | Music.app not reachable for Apple Events |

## Not in scope

dixmix does **not** ship opinionated mix recipes, discovery pipelines, or model prompts. Curation logic lives in **you** (or the user's scripts), using these primitives.