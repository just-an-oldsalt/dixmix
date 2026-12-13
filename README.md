# dixmix

Curated Apple Music playlists on your Mac — built for **you**, **scripts**, and **AI agents**.

dixmix reads what you already play (from the Music app on this machine), finds new songs on Apple Music that fit your taste, and writes fresh mix playlists. No menu-bar app and no server: one command-line tool, JSON in and out.

**Latest release:** [v0.2.0](https://github.com/just-an-oldsalt/dixmix/releases/latest) (signed macOS build).  
**Building an agent?** See [AGENTS.md](AGENTS.md) for the full `--json` contract.

---

## What it does

1. **Reads** your local library (play counts, genres, ratings).
2. **Discovers** catalogue songs you do not own yet.
3. **Builds** up to five genre/mood mixes (~34 tracks each) as playlists in Apple Music.

You can let dixmix pick tracks by rule (`weekly`), or hand the choice to something smarter (`candidates` → your picker → `build --selection`). That second path is how Grok Bot, Claude Code, or a Friday cron job can curate without reimplementing Apple’s APIs.

---

## Install

### Option A — download (easiest)

1. Open [Releases](https://github.com/just-an-oldsalt/dixmix/releases/latest) and download `dixmix-*-macos-arm64.dmg`.
2. Mount the DMG and copy `dixmix` to `~/bin/` (or anywhere on your `PATH`).
3. Ad-hoc sign is **not** required for the released build.

### Option B — build from source

Requires **macOS 14+** and Xcode command-line tools (Swift 6).

```bash
git clone https://github.com/just-an-oldsalt/dixmix.git
cd dixmix
swift build -c release
cp .build/release/dixmix ~/bin/
codesign -s - --force ~/bin/dixmix
```

---

## One-time setup

You need a **MusicKit key** from [Apple Developer](https://developer.apple.com) (Team ID + Key ID + `.p8` file). The repo never contains your credentials.

```bash
mkdir -p ~/.config/dixmix && chmod 700 ~/.config/dixmix
cp ~/Downloads/AuthKey_YOURKEYID.p8 ~/.config/dixmix/

export DIXMIX_TEAM_ID=YOURTEAMID
export DIXMIX_KEY_ID=YOURKEYID
export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_YOURKEYID.p8
export DIXMIX_STOREFRONT=us   # optional
```

Add those `export` lines to `~/.zshrc` if you use them often. **launchd** jobs need the same variables in the plist — the shell profile is not loaded.

The first run will ask macOS for:

- **Media & Apple Music** (read the library)
- **Automation → Music** (replace playlists safely)

Catalogue browsing works with only the developer token. **Writing playlists** also needs you signed into Apple Music on this Mac.

---

## Try it

Human-readable output (progress on stderr):

```bash
dixmix library --summary --json
```

Machine-readable (everything on stdout — use this with agents):

```bash
dixmix candidates --json > menu.json
dixmix build --dry-run --json          # plan only, no writes
dixmix build --json --playlist-prefix "My Mix"   # writes playlists
```

Playlist names look like: `My Mix · Modern Country`.

---

## The five mixes

| Playlist | What goes in |
|----------|----------------|
| Hard Rock & Metal | Hard rock, metal, blues |
| Rock & Alternative | Rock, alternative, indie, punk, … |
| Outlaw & Red Dirt | Outlaw/red-dirt artists, Americana |
| Modern Country | Other country |
| Hip-Hop & Soul | Hip-hop, R&B, reggae |

Outlaw artists are listed in `Sources/DixmixLib/Curator/Buckets.swift` if you want to tune the split.

---

## Commands (cheat sheet)

| Command | What it does |
|---------|----------------|
| `library` | Dump your library as JSON |
| `discover` | New catalogue candidates per mix |
| `candidates` | **Full menu** for a curator (familiar + new pools) |
| `build` | Build playlists (add `--selection file.json` to use your picks) |
| `weekly` | library → discover → build in one step |
| `prune` | Delete old playlists for a `--prefix` |

Always pass **`--json`** when a script or agent parses the output.

---

## Agent / weekly pipeline

Typical flow for something running on **this Mac**:

```text
dixmix candidates --json  →  model or rules pick tracks  →  dixmix build --selection picks.json --json
```

Example script (model optional, with rule-based fallback): `scripts/weekly-curated.sh` and `scripts/curate-prompt.md`.

Minimal selection file:

```json
{
  "mixes": [
    {
      "mix": "Modern Country",
      "tracks": [
        { "artist": "Zach Bryan", "name": "Something in the Orange" },
        { "artist": "Turnpike Troubadours", "name": "Every Girl", "catalog_id": "1440899785" }
      ]
    }
  ]
}
```

Use `catalog_id` from `candidates` when you have it — it avoids wrong song matches later.

---

## Development

```bash
./scripts/test.sh   # build + unit tests + CLI smoke
```

Details for signing a release binary: [RELEASING.md](RELEASING.md).

---

## License

MIT — see [LICENSE](LICENSE).