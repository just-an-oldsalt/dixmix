# Releasing dixmix (CLI)

Ships as a **single macOS binary** in a zip (same general flow as [peek](https://github.com/just-an-oldsalt/peek)
and [poke](https://github.com/just-an-oldsalt/poke) release scripts). No Xcode app, no MusicKit
provisioning profile.

## Prerequisites

1. **Developer ID Application** in the login keychain:

   ```bash
   security find-identity -v | grep "Developer ID Application"
   ```

2. **notarytool** profile (one-time):

   ```bash
   xcrun notarytool store-credentials dixmix-notary \
     --apple-id you@example.com \
     --team-id TEAMID \
     --password '<app-specific-password>'
   ```

   Use `DIXMIX_NOTARY_PROFILE` to pick a different profile name.

3. **GitHub CLI** (`gh auth login`) for `deploy-release.sh`.

## Version bump

Keep these in sync:

- `Sources/DixmixLib/Commands/Dixmix.swift` (`version:`)
- `Info.plist` → `CFBundleShortVersionString`

Commit on your branch, then tag after the release commit: `git tag v0.2.0`.

## Build + notarize

```bash
export SIGN_ID="Developer ID Application: Your Name (TEAMID)"

./scripts/release-cli.sh 0.2.0
```

Outputs:

- `build/release/dixmix` (signed binary)
- `build/release/artifacts/dixmix-0.2.0-macos-<arch>.dmg` (notarized + stapled)
- `build/release/artifacts/SHA256SUMS`

Apple notarization requires a `.dmg`, `.pkg`, or `.zip` archive; bare binaries cannot be
stapled. The DMG contains only the `dixmix` executable — copy it to `~/bin`.

Sign-only (skip Apple notarization): `DIXMIX_SKIP_NOTARIZE=1 ./scripts/release-cli.sh 0.2.0`

## Publish to GitHub

```bash
git push origin HEAD
git push origin v0.2.0
./scripts/deploy-release.sh 0.2.0
```

## Local dev binary

```bash
swift build -c release
cp .build/release/dixmix ~/bin/dixmix
codesign -s - --force ~/bin/dixmix
```

`Package.swift` embeds `Info.plist` at link time for the Media & Apple Music prompt.