# dixmix — notes for AI agents

dixmix is a **local macOS CLI**. Your runtime runs shell commands on the user’s Mac (Grok Bot “on this computer”, Claude Code, scripts). Call `dixmix` with **`--json`** and parse stdout.

Users who install the **[GitHub Release](https://github.com/just-an-oldsalt/dixmix/releases/latest)** do not configure MusicKit keys; the shipped binary is built for that. If the binary was compiled from source without a release pipeline, see [CONTRIBUTING.md](CONTRIBUTING.md).

Run `./scripts/test.sh` after changing Swift code.

## JSON contract

- **`--json`** on every automated invocation.
- **Stdout:** one JSON document, or `{ "error": { "code", "message" } }` on failure.
- **Stderr:** progress only.
- **Exit code:** `0` ok, non-zero on error.

## Commands

### `dixmix library [--summary] --json`

Local Music library (iTunesLibrary): tracks, play counts, genres. `--summary` omits the full track list and keeps totals + taste profile.

### `dixmix search <term> [--limit N] --json`

Apple Music catalogue search. Returns song/artist hits with **ids** for playlist and library writes.

### `dixmix playlist … --json`

| Subcommand | Purpose |
|------------|---------|
| `list` | Library playlists |
| `create --name X [--song-ids …]` | New playlist |
| `set-tracks --name X --song-ids …` | Replace (deletes same name, recreates) |
| `set-tracks … --dry-run` | Preview |
| `delete --name X --confirm` | Delete by exact name |
| `add-to-library --song-ids …` | Add catalogue songs to library |

Writes need the user signed into Apple Music on this Mac and Automation permission for Music when deleting/recreating playlists.

## Suggested loop

1. `dixmix library --summary --json`
2. `dixmix search "…" --json` for catalogue ids
3. `dixmix playlist list --json`
4. `dixmix playlist create` or `set-tracks`

Ask before `delete --confirm` or overwriting a playlist unless the user already asked.

## Error codes

| `code` | Meaning |
|--------|---------|
| `credentials_missing` | Local/source build without MusicKit env (not expected on release DMG) |
| `confirm_required` | `delete` needs `--confirm` |
| `no_tracks` | Empty `--song-ids` |
| `music_unavailable` | Music.app not reachable |

## Scope

No built-in curation recipes. Playlist logic is yours; dixmix is library + search + playlist I/O.