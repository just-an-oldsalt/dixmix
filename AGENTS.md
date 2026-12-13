# dixmix agent integration

macOS-only CLI. Apple Music library read + catalogue discovery + playlist writes.
**No network service.** Invoke the binary on the Mac that runs Music.app.

## Contract

- Pass **`--json`** on every command.
- **stdout**: valid JSON result, or on failure `{ "error": { "code", "message" } }`.
- **stderr**: human/progress logs only.
- **exit**: `0` on success. On failure the exit code is non-zero. With `--json`, parse the error object on stdout.

Binary: `swift build -c release` → `.build/release/dixmix`, or install to `~/bin/dixmix`.

Before changing curation logic, run `./scripts/test.sh` (spread, buckets, ownership, JSON seams).

## Environment

| Variable | Required | Notes |
|----------|----------|--------|
| `DIXMIX_TEAM_ID` | yes | Apple Developer Team ID |
| `DIXMIX_KEY_ID` | yes | MusicKit key ID |
| `DIXMIX_KEY_PATH` | no | `.p8` path. Default `~/.config/dixmix/AuthKey.p8` |
| `DIXMIX_STOREFRONT` | no | default `us` |
| `DIXMIX_PLAYLIST_PREFIX` | no | playlist names are `<prefix> · <mix>` |

Catalogue reads need only the developer token. **Commits** (writes) need a Music User
Token. StoreKit prompts on first write.

## Typical flows

### Read-only (safe to automate)

```bash
dixmix library --summary --json
dixmix discover --json
dixmix candidates --json
dixmix build --dry-run --json
```

### External curator (recommended)

1. `dixmix candidates --json` → menu with `familiar_pool`, `known_new_pool`, `new_artist_pool` per mix.
2. Agent chooses tracks and order. Write `selection.json`:

```json
{
  "mixes": [
    {
      "mix": "Modern Country",
      "tracks": [
        { "artist": "…", "name": "…", "source": "familiar" },
        { "artist": "…", "name": "…", "catalog_id": "1440899785", "source": "known_new" }
      ]
    }
  ]
}
```

3. Preview: `dixmix build --selection selection.json --dry-run --json`
4. Commit: `dixmix build --selection selection.json --json`. The user can need to approve Music access.

Only `artist` and `name` are required. Use `catalog_id` from `candidates` to avoid search mismatches.

### Deterministic fallback

```bash
dixmix weekly --json --playlist-prefix dix-mix
```

## Grok Bot / remote chat on Mac

Grok Bot cannot reach localhost MCP on your laptop. Pattern that works:

- **Execution on this computer** (or any agent with shell on the Mac).
- Working dir: `~/music-curator/runs/<timestamp>/` for artifacts.
- **Dry-run first**. Confirm with the user before dropping `--dry-run`.
- Prefix: `dix-mix` (or `DIXMIX_PLAYLIST_PREFIX`).

See `scripts/weekly-curated.sh` for an unattended `candidates → model → build --selection`
pipeline with `weekly` fallback.

## Mix names (exact)

- Hard Rock & Metal
- Rock & Alternative
- Outlaw & Red Dirt
- Modern Country

## Permissions (first run)

- Media & Apple Music (library via `iTunesLibrary`)
- Automation → Music.app (playlist replace via Apple Events / `osascript`)

## Do not

- Run dixmix on a cloud VM without that machine’s library and Music subscription.
- Parse stderr as JSON.
- Write playlists without user approval in an interactive chat integration.