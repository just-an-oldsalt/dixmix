# dixmix

An **agent-friendly** Apple Music curator CLI for macOS — a native Swift port of a
proven Python prototype. It reads your local library, discovers catalogue
candidates, and builds five blended "daily-mix" playlists.

Everything is designed to be driven by another program: **every command speaks
`--json` on stdout, keeps all human/progress text on stderr, and returns
meaningful exit codes** (0 on success; non-zero with a JSON error object on
failure). stdout is always either a valid result document or a valid error
document.

## The five mixes

| Mix | How tracks are chosen |
|-----|-----------------------|
| Hard Rock & Metal | genre (Hard Rock, Metal, Blues) |
| Rock & Alternative | genre (Rock, Alternative, Indie, Southern Rock, Punk, …) |
| Outlaw & Red Dirt | **artist split** — Country/Folk by a known outlaw/red-dirt artist, plus Americana |
| Modern Country | Country not in the outlaw set |
| Hip-Hop & Soul | genre (Hip-Hop/Rap, R&B/Soul, Reggae) |

Country can't be split by genre (almost everything is tagged plain "Country"),
so a curated `OUTLAW_ARTISTS` set routes those artists to *Outlaw & Red Dirt*;
any other Country track lands in *Modern Country*. Rebalance by editing the set
in `Sources/dixmix/Curator/Buckets.swift`.

## The blend

Each mix targets **~50% familiar / ~25% new-from-known-artists / ~25%
new-to-you-artists**, tunable with `--new-ratio`:

- `familiar` = `round(targetPerMix × (1 − newRatio))` — your top-played library
  tracks in that lane (play count > 3, capped at 2 per artist).
- the remaining slots split evenly between the two discovery lanes.

Default `--new-ratio 0.5` gives the 50/25/25 split. `targetPerMix` is 34.

## Commands

### `dixmix library`
Read the local library (via `iTunesLibrary`) and emit a snapshot.

```
dixmix library --json > snapshot.json
dixmix library --summary --json     # profile only, omit the track array
```

### `dixmix discover`
Produce the two candidate streams per mix from the Apple Music catalogue.
Catalogue reads need **only** the developer token (no user sign-in).

```
dixmix discover --json                          # reads the live library
dixmix discover --snapshot snapshot.json --json # reuse a snapshot
dixmix discover --mix "Modern Country" --json   # single mix
```

### `dixmix build`
Blend the mixes and (unless `--dry-run`) write "&lt;prefix&gt; · &lt;name&gt;" library
playlists. `--dry-run` needs only the developer token; committing needs a Music
User Token.

```
dixmix build --dry-run --json                   # plan only, no writes, no MUT prompt
dixmix build --new-ratio 0.4 --json             # 60% familiar
dixmix build --playlist-prefix dix-mix --json   # write "dix-mix · <name>"
dixmix build --familiar-rotation 0 --json       # freeze the familiar lane
dixmix build --snapshot snap.json --candidates cands.json --json
dixmix build --mix "Hip-Hop & Soul" --json
```

### `dixmix weekly`
The full pipeline: library → discover → build (commits by default).

```
dixmix weekly --json
dixmix weekly --dry-run --json
```

### `dixmix prune`
Delete the playlists written under a prefix — for retiring an old
`--playlist-prefix` after a rename. Previews unless `--confirm`.

```
dixmix prune --prefix Mix                       # list what would go
dixmix prune --prefix Mix --confirm             # delete them
dixmix prune --prefix Mix --any-suffix --confirm  # include retired mix names
```

## Playlist naming

Playlists are named `<prefix> · <mix>`. The prefix resolves in this order:

1. `--playlist-prefix` on `build` / `weekly`
2. `$DIXMIX_PLAYLIST_PREFIX`
3. the built-in default, `Mix`

The separator (`·`) is fixed — cleanup and `prune` match on the
`"<prefix> · "` stem. Renaming the prefix does **not** rename existing
playlists: the old ones simply stop being rebuilt, so follow a rename with
`dixmix prune --prefix <old> --confirm`.

## Familiar-lane rotation

The familiar half of each mix used to be `sorted by playCount` — a pure function
of the library, so every weekly run rebuilt the identical half. (Two consecutive
scheduled runs produced 17/17 identical familiar tracks in four of the five
mixes.)

Each eligible track is now scored as
`(1 − rotation) × quality + rotation × jitter`, where `quality` is its percentile
rank by net plays and `jitter` is a stable hash of the rotation seed and the
track's persistent ID. `--familiar-rotation` (default `0.2`) is the dial: `0`
restores the old frozen top-N exactly, `1` ignores play counts entirely.

The seed defaults to the current ISO week, so it advances once per scheduled run
while any number of runs *within* a week — a `--dry-run` preview and the commit
that follows it — reproduce the same playlist. `--rotation-seed` pins it
explicitly. Measured over 12 simulated weeks on this library, the default turns
over ~50% of the familiar lane per week, keeps the mean play count of a pick at
~81 (vs ~94 frozen), and reaches 239 distinct tracks instead of the same 85.

## Why discovery used to run dry

Two separate mechanisms starved the `known_new` and `new_artist` lanes; by the
third weekly run `known_new` was **0 for four of the five mixes**, and both
country mixes returned no new artists at all.

**Frozen seeds.** Seeds were the top `seedsPerMix` artists by play count — a pure
function of the library, so every run asked the catalogue about the same five
artists, walked the same five similar-artist neighbourhoods, and requested the
same catalogue gaps. Once those were absorbed there was nothing left to find. On
this library 5 of 42–305 artists per mix were ever consulted; Tyler Childers,
Colter Wall, Metallica and Arctic Monkeys were never seeded once. Seeds now
rotate weekly (`--seed-rotation`, default `0.35`) on the same quality/jitter blend
as the familiar lane, so a different neighbourhood is explored each week — 13
distinct Outlaw seeds over 6 weeks instead of the same 5.

**Ownership meant "in the library".** Writing a playlist from catalogue song IDs
*adds those songs to the library*, so every artist discovered on Friday was
"owned" by the next Friday and permanently barred from the new-to-you lane. The
library was recording dixmix's own suggestions and reading them back as taste.
``Ownership`` now splits the question in two:

- **Songs** stay strict — anything in the library is never suggested again, so
  nothing repeats week to week.
- **Artists** go by engagement: `minPlaysKnownArtist` total plays, or
  `minTracksKnownArtist` tracks, or a most-recent addition older than
  `establishedArtistDays`. Two unplayed tracks that landed last Friday don't make
  someone an artist you know, so they stay eligible and discovery digs deeper into
  their catalogue instead of dropping them.

Both lanes also over-fetch (`topSongsLookup`) and then keep the first N *unowned*
results, so a seed whose popular tracks are all already in the library still
contributes instead of returning nothing.

Combined effect on one live run, same library, same week:

| mix | `known_new` before → after | `new_artist` before → after |
|---|---|---|
| Hard Rock & Metal | 0 → 31 | 6 → 16 |
| Rock & Alternative | 0 → 37 | 16 → 16 |
| Outlaw & Red Dirt | 0 → 9 | 0 → 16 |
| Modern Country | 0 → 45 | 0 → 15 |
| Hip-Hop & Soul | 5 → 43 | 9 → 14 |

## JSON schemas

All output uses `snake_case` keys, sorted and pretty-printed for stable diffs.

### Error (any command, on failure — exit non-zero)
```json
{ "error": { "code": "unknown_mix", "message": "…" } }
```

### `library`  →  Snapshot
```json
{
  "generated": "2026-07-18T20:00:00Z",
  "track_count": 4000,
  "profile": {
    "generated": "…",
    "total_tracks": 4000,
    "total_plays": 90000,
    "total_skips": 1800,
    "discovery_pool_size": 1000,
    "genres":      [ { "name": "Rock", "tracks": 512, "plays": 2011, "skips": 88 } ],
    "top_artists": [ { "name": "An Artist", "tracks": 42, "plays": 3110, "skips": 12 } ]
  },
  "tracks": [
    {
      "persistent_id": "A1B2C3D4E5F60718",
      "title": "…", "artist": "…", "album": "…", "genre": "…",
      "play_count": 37, "skip_count": 2, "rating": 80,
      "last_played": "2026-07-01T09:12:00Z"
    }
  ]
}
```
`genres` are sorted by plays desc then name; `top_artists` is the top 40 by the
same order. `--summary` emits the same shape with `tracks: []`.

### `discover`  →  DiscoveryResult
```json
{
  "generated": "…",
  "mixes": [
    {
      "mix": "Modern Country",
      "seeds": ["Parker McCollum", "…"],
      "new_artists": ["…"],
      "known_new": [
        { "id": "1440…", "artist": "…", "name": "…", "date": "2026-05-01",
          "genres": ["Country"], "via": "catalogue gap · Parker McCollum" }
      ],
      "new_artist": [
        { "id": "1550…", "artist": "…", "name": "…", "date": "2025-11-03",
          "genres": ["Country"], "via": "new artist · …" }
      ],
      "genre_rejected": [
        { "artist": "Steve Marina", "name": null,
          "genres": ["House"], "via": "similar artist · Deftones" }
      ]
    }
  ]
}
```
`known_new.via` is one of `new release · <seed>` or `catalogue gap · <seed>`;
`new_artist.via` is `new artist · <artist>`. Mixes are always in build order.

`genre_rejected` lists candidates the genre screen dropped, so an off-genre
result is diagnosable rather than invisible — if a lane looks thin, read this
first. A `null` `name` means a whole artist was screened out before their songs
were fetched. `genres` is absent from candidate files written by older builds; it
decodes as empty, which screens as "no evidence" and is kept, so `--candidates`
against an old file behaves exactly as it did.

### `build`  →  BuildResult
```json
{
  "generated": "…",
  "new_ratio": 0.5,
  "playlist_prefix": "dix-mix",
  "familiar_rotation": 0.2,
  "rotation_seed": "2026-W30",
  "committed": true,
  "mixes": [
    {
      "mix": "Modern Country",
      "counts": { "familiar": 17, "known_new": 8, "new_artist": 9, "total": 34 },
      "familiar":   [ { "source": "familiar",   "catalog_id": null, "persistent_id": "A1B2…",
                        "artist": "…", "name": "…", "via": null } ],
      "known_new":  [ { "source": "known_new",  "catalog_id": "1440…", "persistent_id": null,
                        "artist": "…", "name": "…", "via": "catalogue gap · …" } ],
      "new_artist": [ { "source": "new_artist", "catalog_id": "1550…", "persistent_id": null,
                        "artist": "…", "name": "…", "via": "new artist · …" } ]
    }
  ],
  "playlists": [
    { "mix": "Modern Country", "name": "dix-mix · Modern Country", "playlist_id": "p.…",
      "cleanup": { "method": "apple-events", "deleted": 1,
                   "remaining_in_listing": 0, "error": null },
      "familiar_resolved": 15, "familiar_unmatched": 2, "total_added": 32, "error": null }
  ],
  "note": null
}
```
The `mixes` array is the pure plan (no network). `playlist_prefix`,
`familiar_rotation`, and `rotation_seed` record the settings this build ran
with — enough to reproduce it exactly. `playlists` records the actual writes and
is `null` for `--dry-run`; each entry reports how the previous same-name playlist
was removed (`cleanup`), how many familiar tracks were resolved to catalogue IDs
(`familiar_resolved`), how many were skipped as not-on-catalogue
(`familiar_unmatched`), and the `total_added` count of songs written to the
playlist (familiar-resolved + both new lanes). A per-playlist write failure sets
that entry's `error` and leaves `playlist_id: null` without aborting the others.
`note` carries the dry-run caveat (familiar tracks are not catalogue-resolved
during `--dry-run`) and is `null` on committed runs.

### `weekly`  →  WeeklyResult
```json
{
  "generated": "…",
  "profile":   { /* TasteProfile, as above */ },
  "discovery": { /* DiscoveryResult */ },
  "build":     { /* BuildResult */ }
}
```

## Build & sign

`swift build` compiles the code. To actually *run* it, the binary needs an
embedded `Info.plist` (for `NSAppleMusicUsageDescription`) and an ad-hoc code
signature so macOS will present the Media & Apple Music permission prompt:

```bash
# 1. Compile
swift build -c release

# 2. Re-link with the Info.plist embedded in the __TEXT __info_plist section
BIN=.build/release/dixmix
swiftc -O -sectcreate __TEXT __info_plist Info.plist \
  $(find Sources -name '*.swift') \
  -I .build/release/Modules \
  -L .build/release -lArgumentParser \
  -framework iTunesLibrary -framework StoreKit \
  -o dixmix-signed
#   (or add the linker flags to the executableTarget in Package.swift:
#    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist)

# 3. Ad-hoc sign so the entitlement/usage-description takes effect
codesign -s - --force dixmix-signed

# 4. First run triggers the permission prompt
./dixmix-signed library --json
```

## Setup

Credentials come from the environment, never from source — the repository
carries no account identifiers. You need an Apple Developer account with a
MusicKit key (`AuthKey_*.p8`):

| variable | what | required |
|---|---|---|
| `DIXMIX_TEAM_ID` | Apple developer Team ID (JWT `iss`) | yes |
| `DIXMIX_KEY_ID` | MusicKit key ID (JWT header `kid`) | yes |
| `DIXMIX_KEY_PATH` | path to the `.p8` private key | no — defaults to `~/.config/dixmix/AuthKey.p8` |
| `DIXMIX_STOREFRONT` | storefront country code | no — defaults to `us` |

```bash
mkdir -p ~/.config/dixmix && chmod 700 ~/.config/dixmix
cp ~/Downloads/AuthKey_ABCDE12345.p8 ~/.config/dixmix/
cat >> ~/.zshrc <<'SH'
export DIXMIX_TEAM_ID=YOURTEAMID
export DIXMIX_KEY_ID=ABCDE12345
export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_ABCDE12345.p8
export DIXMIX_STOREFRONT=us
SH
```

The Team ID and Key ID are identifiers, not secrets — the `.p8` is the only
secret, and `.gitignore` excludes `*.p8`. They are still kept out of source so a
checkout isn't tied to one account. Missing credentials fail immediately with
`credentials_missing` rather than an opaque 401 several requests into a run.

**launchd does not read shell profiles.** A LaunchAgent needs the same values in
its own `EnvironmentVariables` block, or the scheduled run fails while manual
runs succeed.

## Design notes / tradeoffs

- **Native, no AppleScript.** Library reads use `iTunesLibrary`
  (`ITLibrary(apiVersion:"1.1")`, `.kindSong`). `favorited`/`disliked` don't
  exist in that framework, so curation runs purely on `play_count`,
  `skip_count`, and `rating`; nothing is excluded on a "disliked" flag.
- **Developer token** is an ES256 JWT signed locally with CryptoKit
  (`P256.Signing.PrivateKey(pemRepresentation:)`). The JWS signature is the raw
  `r‖s` (`rawRepresentation`), **not** DER.
- **Music User Token** is minted via `SKCloudServiceController`. That class is
  soft-deprecated on macOS 15+, but it remains the only way for an unprovisioned
  CLI to obtain a user token without a provisioned MusicKit app + web sign-in —
  so it's kept deliberately (see `MusicUserToken.swift`).
- **Writes vs. the Python original.** The prototype built playlists by
  AppleScript-duplicating library tracks by persistent ID. The REST API has no
  "add by iTunesLibrary persistent ID," so at commit time each familiar track is
  **catalogue-searched** (`types=songs`) and matched back to a catalogue song ID
  by normalized artist + title (artist is matched strictly, so a familiar track
  never resolves to another artist's cover). Familiar tracks that aren't on the
  catalogue are skipped and counted (`familiar_unmatched`). The playlist is then
  built from the full ordered blend — familiar-resolved + `known_new` +
  `new_artist` — so a mix is the whole ~33-track list, not just the new songs.
- **Idempotent rebuilds cannot be done over REST.** The Apple Music API's
  Playlists endpoints are additive only — get contents, create a playlist, append
  tracks to one. There is no delete-playlist and no remove-tracks operation, so
  "replace this playlist" is not expressible in REST at all, and a REST-only
  rebuild duplicates instead of replacing. Cleanup therefore goes through
  Music.app via Apple Events, which sees the real local library with no iCloud
  listing lag:
  `tell application "Music" to delete (every user playlist whose name is "…")`.
  The script counts matches before deleting and returns that count, so the log
  reports `cleanup — removed 1, verified clear` rather than an exit status.
  Earlier revisions attempted `DELETE /v1/me/library/playlists/{id}` first and
  fell back on failure; **every** run took the fallback, which is why the log
  carried "REST DELETE refused" on all five playlists every week. That attempt
  has been removed — it was a guaranteed wasted round-trip and a misleading log
  line. After deleting, the REST library listing is re-read to verify nothing
  with that name survives; the result is advisory, because that listing lags
  iCloud sync, so a non-zero count is reported as `n still in listing (iCloud
  lag?)` rather than treated as a failure.
- **Genre screening on discovery.** `view=similar-artists` is a
  listening-behaviour graph, not a genre graph — seeding on Machine Head and
  Deftones returns house and dance producers, whose top songs then landed
  directly in "Hard Rock & Metal". Both artists and songs carry `genreNames` in
  responses already being fetched, so candidates are screened for free at both
  levels (`Buckets.genreVerdict`). The screen rejects only on *positive* evidence
  of belonging elsewhere: a *precise* genre mapping to an unrelated mix, or one
  of `Buckets.foreignGenres`. Everything else passes. Four exemptions were each
  forced by a real false positive on live data:
  - **Related mixes don't conflict.** Apple tags Seether "Hard Rock", which must
    not disqualify it from "Rock & Alternative"; it tags Blackberry Smoke and
    Whiskey Myers' "Rolling Stone" plain "Rock", which must not disqualify them
    from "Outlaw & Red Dirt".
  - **"Pop" is not foreign.** It is the only genre on Frank Ocean and it sits on
    Dr. Dre's "Still D.R.E." — both of which a Pop-as-foreign rule threw out of
    "Hip-Hop & Soul".
  - **Vague genres aren't evidence.** "Singer/Songwriter" can *match* a country
    mix but never counts against another one; treating it as evidence threw Sam
    Fender out of "Rock & Alternative".
  - **`outlawArtists` wins outright.** A name on that list belongs in the country
    lanes whatever the tag says — the only thing that reliably rescues acts
    straddling country and southern rock.

  Rejections are kept in the output as `genre_rejected` rather than silently
  dropped. What it catches on a live run: house and dance producers out of
  "Hard Rock & Metal", Kevin Gates and Post Malone out of "Rock & Alternative",
  Five Finger Death Punch out of "Hip-Hop & Soul", and Rascal Flatts' "Life Is a
  Highway" — tagged Soundtrack/Disney/Children's Music — out of "Modern Country".
- **Determinism.** Seed selection and similar-artist voting add an explicit name
  tiebreak (the Python version leaned on dict insertion order), and mixes are
  always emitted in `MIX_ORDER`, so JSON shapes and ordering are stable across
  runs even though discovery fans out concurrently.
```
