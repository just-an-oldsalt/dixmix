# dixmix

**Agent-friendly Apple Music curator for macOS.** Reads your local library,
discovers catalogue candidates, and builds blended mix playlists.

Built for automation: shells, cron, LaunchAgents, and agents that can run a
command on your Mac (Grok Bot “execution on this computer”, Claude Code, custom
loops). There is no background server, only the `dixmix` binary.

**Machine contract:** every command supports `--json`. JSON on stdout, logs on
stderr, meaningful exit codes. See [AGENTS.md](AGENTS.md) for integrators.

## Development

```bash
./scripts/test.sh    # release build + swift test + CLI smoke
swift test           # unit tests only
```

CI runs `swift test` and a release build on every push to `main` (see `.github/workflows/ci.yml`).

## Quick start

```bash
# Requires macOS 14+, Xcode command-line tools / Swift 6
swift build -c release
cp .build/release/dixmix ~/bin/dixmix
codesign -s - --force ~/bin/dixmix   # ad-hoc sign for permission prompts

export DIXMIX_TEAM_ID=YOURTEAMID
export DIXMIX_KEY_ID=YOURKEYID
export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_YOURKEYID.p8

dixmix library --summary --json
dixmix candidates --json | head -c 2000
```

Credentials are **yours** (MusicKit key in `~/.config/dixmix/`). The repo ships
no Apple account identifiers.

## The four mixes

| Mix | Lane logic |
|-----|------------|
| Hard Rock & Metal | genre |
| Rock & Alternative | genre |
| Outlaw & Red Dirt | country artists on the outlaw list + Americana |
| Modern Country | other country |

Tune the outlaw artist set in `Sources/dixmix/Curator/Buckets.swift`.

## Commands

| Command | Purpose |
|---------|---------|
| `library` | Snapshot of local library (+ optional `--summary`) |
| `discover` | Catalogue candidates not already owned |
| `candidates` | Full per-mix **menu** for an external chooser |
| `build` | Blend (or `--selection`) and write playlists |
| `weekly` | library → discover → build |
| `prune` | Remove playlists under a `--prefix` |

Examples:

```bash
dixmix library --json > snapshot.json
dixmix candidates --json > menu.json
dixmix build --dry-run --json
dixmix build --selection sel.json --playlist-prefix dix-mix --json
dixmix weekly --dry-run --json
```

### Curated builds (`--selection`)

Let an agent (or `scripts/weekly-curated.sh`) choose tracks:

```json
{
  "mixes": [
    {
      "mix": "Modern Country",
      "tracks": [
        { "artist": "Zach Bryan", "name": "Something in the Orange", "source": "familiar" },
        { "artist": "Turnpike Troubadours", "name": "Every Girl",
          "catalog_id": "1440899785", "source": "known_new" }
      ]
    }
  ]
}
```

Omitted mixes are left alone. Included mixes replace that playlist wholesale.
`catalog_id` from `candidates` avoids catalogue search mismatches.

`scripts/weekly-curated.sh` runs `candidates` → model → `build --selection`, with
`weekly` as fallback. For launchd, copy the script and `curate-prompt.md` to
`~/bin/`. Do not leave them under `~/Documents/` (TCC blocks scheduled reads there).

## Playlist naming

`<prefix> · <mix>`. Prefix comes from `--playlist-prefix`, `DIXMIX_PLAYLIST_PREFIX`, or
default `Mix`. Renaming the prefix does not rename old playlists. Use
`dixmix prune --prefix <old> --confirm`.

## Setup

| Variable | Required | Notes |
|----------|----------|-------|
| `DIXMIX_TEAM_ID` | yes | Developer Team ID |
| `DIXMIX_KEY_ID` | yes | MusicKit key ID |
| `DIXMIX_KEY_PATH` | no | defaults to `~/.config/dixmix/AuthKey.p8` |
| `DIXMIX_STOREFRONT` | no | default `us` |

Developer token = ES256 JWT (CryptoKit). Music User Token via StoreKit for writes.
First run prompts for Media & Apple Music and for controlling Music.app (playlist
cleanup uses Apple Events).

## Release

[RELEASING.md](RELEASING.md) and `scripts/release-cli.sh` for Developer ID sign and
optional notarization of the CLI binary.

## JSON shapes

All keys are `snake_case`, sorted, pretty-printed.

**Error** (non-zero exit):

```json
{ "error": { "code": "unknown_mix", "message": "…" } }
```

**`library`**: `generated`, `track_count`, `profile`, `tracks[]` with
`persistent_id`, `play_count`, `skip_count`, `rating`, and related fields.
`--summary` sets `tracks` to `[]`.

**`discover` / `candidates`**: per-mix pools with `catalog_id` on catalogue
entries. Run a command with `--json` for full field detail.

**`build`**: includes `mixes[]` (plan) and `playlists[]` (writes). On `--dry-run`,
`playlists` is `null`. Also `committed`, `playlist_prefix`, and rotation fields.

**`weekly`**: `{ profile, discovery, build }`.

## License

MIT. See [LICENSE](LICENSE).