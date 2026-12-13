# Contributing & building from source

End users should install the **[signed release](https://github.com/just-an-oldsalt/dixmix/releases/latest)**. This file is for developers and for running an unsigned local build.

## Requirements

- macOS 14+
- Xcode command-line tools (Swift 6)
- A **MusicKit key** from [Apple Developer](https://developer.apple.com) (Team ID, Key ID, `.p8` file)

Catalogue search and playlist writes need a **developer token**. Signed **releases** embed the maintainer’s key at build time. When you compile locally, export the variables below (or run `./scripts/generate-bundled-musickit.sh` before `swift build` to mimic a release binary).

## MusicKit environment

```bash
mkdir -p ~/.config/dixmix && chmod 700 ~/.config/dixmix
cp ~/Downloads/AuthKey_YOURKEYID.p8 ~/.config/dixmix/

export DIXMIX_TEAM_ID=YOURTEAMID
export DIXMIX_KEY_ID=YOURKEYID
export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_YOURKEYID.p8
export DIXMIX_STOREFRONT=us   # optional
```

Never commit `.p8` files or real Team/Key IDs to git.

## Build & test

```bash
git clone https://github.com/just-an-oldsalt/dixmix.git
cd dixmix
swift build -c release
cp .build/release/dixmix ~/bin/
codesign -s - --force ~/bin/dixmix   # ad-hoc sign for local runs

./scripts/test.sh
```

`./scripts/test.sh` always resets `BundledMusicKit.swift` to the stub and asserts `search` returns `credentials_missing` without env vars. Unit tests cover env-vs-bundled resolution and JWT signing.

## Layout

| Path | Purpose |
|------|---------|
| `Sources/DixmixLib/` | Library (commands, Music API, library reader) |
| `Sources/dixmix/Entry.swift` | Thin `@main` executable |
| `Tests/dixmixTests/` | Unit tests |
| `AGENTS.md` | Command reference and `--json` contract for AI agents |
| `RELEASING.md` | Signed / notarized DMG for GitHub Releases |

## Releasing

Maintainers: see [RELEASING.md](RELEASING.md). Build with `SIGN_ID` set; notarized DMGs are what README points users at.