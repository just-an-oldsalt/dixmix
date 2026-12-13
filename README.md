# dixmix

**Apple Music, from your Mac, in a form your tools can use.**

dixmix is a small command-line app for macOS. It reads your Music library, searches the Apple Music catalogue, and creates or updates playlists. There is no menu-bar app and no background server: one binary, run from Terminal (or from Grok Bot / Claude Code when they execute commands on your computer).

If you are building or driving an AI agent, start with **[AGENTS.md](AGENTS.md)**. Every command accepts **`--json`** so automation gets clean JSON on stdout and log lines on stderr.

---

## Why this exists

MusicKit and Apple’s APIs are awkward to wire up inside a chat bot. dixmix does the Mac-specific work once (library access, tokens, talking to the Music app) so an agent can say:

- “What genres does this person actually play?”
- “Find this song on Apple Music.”
- “Make a playlist called … with these tracks.”

The agent supplies the judgment; dixmix supplies the plumbing.

**What it does not do:** there is no built-in “weekly mix” recipe, discovery pipeline, or playlist curation logic. That stays in your agent or your scripts.

---

## Get dixmix

| Way | When |
|-----|------|
| **[GitHub Releases](https://github.com/just-an-oldsalt/dixmix/releases/latest)** | Easiest: download the signed `.dmg`, copy `dixmix` to `~/bin` |
| **Build from source** | You want the latest commit or you are hacking on the repo |

Build from source (macOS 14+, Xcode command-line tools):

```bash
git clone https://github.com/just-an-oldsalt/dixmix.git
cd dixmix
swift build -c release
cp .build/release/dixmix ~/bin/
codesign -s - --force ~/bin/dixmix
```

Check it:

```bash
dixmix --version
dixmix library --help
```

---

## One-time setup (MusicKit)

You need a **MusicKit key** from the [Apple Developer portal](https://developer.apple.com): Team ID, Key ID, and the downloaded `.p8` file. Do not commit keys to git.

```bash
mkdir -p ~/.config/dixmix && chmod 700 ~/.config/dixmix
cp ~/Downloads/AuthKey_YOURKEYID.p8 ~/.config/dixmix/

export DIXMIX_TEAM_ID=YOURTEAMID
export DIXMIX_KEY_ID=YOURKEYID
export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_YOURKEYID.p8
export DIXMIX_STOREFRONT=us   # optional, default US storefront
```

Add those `export` lines to `~/.zshrc` if you use them often. Scheduled jobs (launchd, cron) need the same variables in their environment; the shell profile is not loaded automatically.

**macOS permissions** (first run):

- **Media & Apple Music** — read your library
- **Automation → Music** — delete or recreate playlists safely via the Music app

Browsing the catalogue (`search`) needs only the developer token. **Changing playlists or adding to the library** needs you signed into Apple Music on this Mac.

---

## Commands at a glance

| What you want | Command |
|---------------|---------|
| Library snapshot (plays, genres, tracks) | `dixmix library [--summary] --json` |
| Search Apple Music | `dixmix search "query" --json` |
| List your playlists | `dixmix playlist list --json` |
| New playlist | `dixmix playlist create --name "…" --song-ids id1,id2 --json` |
| Replace a playlist’s tracks | `dixmix playlist set-tracks --name "…" --song-ids … --json` |
| Delete playlists by exact name | `dixmix playlist delete --name "…" --confirm --json` |
| Add songs to your library | `dixmix playlist add-to-library --song-ids … --json` |

Song IDs come from `search` (or anywhere you already have catalogue IDs).

### Example session

```bash
# Taste summary for an agent (no full track dump)
dixmix library --summary --json

# Resolve catalogue IDs
dixmix search "Zach Bryan Something in the Orange" --json

# Apply a playlist
dixmix playlist set-tracks --name "Sunday picks" --song-ids "1440899785" --json
```

---

## Developing

```bash
./scripts/test.sh    # release build, unit tests, CLI smoke
```

Signed/notarized releases: [RELEASING.md](RELEASING.md).

---

## License

MIT — see [LICENSE](LICENSE).