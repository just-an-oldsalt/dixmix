# Releasing dixmix

`scripts/release.sh` builds a signed, notarized, stapled `dixmix-<version>.dmg`
for direct download. dixmix ships **sandboxed** with the **Hardened Runtime**,
signed with a **Developer ID Application** identity.

```bash
TEAM_ID=ABCDE12345 \
SIGN_ID="Developer ID Application: Your Name (ABCDE12345)" \
NOTARY_PROFILE=dixmix-notary \
PROVISIONING_PROFILE_SPECIFIER="dixmix Developer ID" \
./scripts/release.sh
```

## What the script does
1. **Preflight** — verifies a `Developer ID Application` cert is in the keychain
   and the `notarytool` profile exists; warns if no provisioning profile is set.
2. **Archive** — `xcodebuild archive`, Release, `generic/platform=macOS`,
   `CODE_SIGN_STYLE=Manual`, `CODE_SIGN_IDENTITY="$SIGN_ID"`,
   `DEVELOPMENT_TEAM=$TEAM_ID`, `ENABLE_HARDENED_RUNTIME=YES` (App Sandbox stays
   ON), plus `PROVISIONING_PROFILE_SPECIFIER` when provided.
3. **Export** — `-exportArchive` with a `developer-id` / `signingStyle=manual`
   `ExportOptions.plist` (includes a `provisioningProfiles` map when the profile
   env is set).
4. **Verify** — `codesign --verify --strict --deep` + Hardened Runtime flag check.
5. **DMG** — `hdiutil create` (UDZO) from a stage dir with an `/Applications`
   symlink; `codesign` the dmg.
6. **Notarize + staple** — `xcrun notarytool submit --wait`, then
   `xcrun stapler staple` the **app** and the **dmg**.
7. **Assert + checksum** — `spctl -a -vvv --type execute` on the app; write
   `SHA256SUMS`.

Artifacts land in `build/release/artifacts/`.

## Human-only one-time prerequisites

These require Apple credentials/portal access and are done once by a human
(the parent coordinates them). The script does not and cannot create them.

### 1. Developer ID Application certificate
In Xcode → Settings → Accounts → Manage Certificates → **+ → Developer ID
Application**. Confirm with:
```bash
security find-identity -v | grep "Developer ID Application"
```

### 2. notarytool keychain profile
Store credentials once (App-Store-Connect app-specific password path):
```bash
xcrun notarytool store-credentials dixmix-notary \
    --apple-id you@example.com \
    --team-id ABCDE12345 \
    --password <app-specific-password>
```
(Generate the app-specific password at appleid.apple.com → Sign-In & Security →
App-Specific Passwords.) Verify:
```bash
xcrun notarytool history --keychain-profile dixmix-notary
```

### 3. Developer ID provisioning profile with MusicKit  ← the MusicKit gotcha
A Developer-ID (non–App-Store) build that links **MusicKit** must be signed with
a **Developer ID provisioning profile** for `com.oldsalt.dixmix` that includes
the **MusicKit App Service**. The App ID already has MusicKit enabled (from the
development capability), but Developer ID distribution still needs the profile
embedded — automatic signing does **not** create Developer ID profiles for you.

Create/download it at
[developer.apple.com → Certificates, Identifiers & Profiles → Profiles → +]:
- **Profile type:** Developer ID (macOS, direct distribution).
- **App ID:** `com.oldsalt.dixmix` (it already lists the MusicKit App Service).
- **Certificate:** your Developer ID Application cert.

Then either:
- Double-click the downloaded `.provisionprofile` to install it and pass its
  **name** via `PROVISIONING_PROFILE_SPECIFIER="…"`, or
- Set the same `PROVISIONING_PROFILE_SPECIFIER` build setting on the target.

If MusicKit calls fail at runtime in a distributed build ("no valid MusicKit
tokens" / authorization errors), a missing or wrong provisioning profile is the
usual cause.

## Prerequisites checklist (crisp)
- [ ] `Developer ID Application` cert in login keychain.
- [ ] `notarytool` profile `dixmix-notary` created via `store-credentials`.
- [ ] App-specific password generated for the Apple ID.
- [ ] Developer ID **provisioning profile** for `com.oldsalt.dixmix` **with the
      MusicKit App Service**, installed; its name exported as
      `PROVISIONING_PROFILE_SPECIFIER`.
- [ ] `MARKETING_VERSION` bumped in the project (the dmg is named from it).

## Notes / hardening options
- The script notarizes the **dmg** (which notarizes the app inside by CDHash),
  then staples both the standalone app and the dmg. For a fully offline-valid
  copy *inside* the dmg, notarize + staple the `.app` first and build the dmg
  from the stapled app (peek's flow) — swap the ordering if you distribute the
  app extracted from the dmg.
- App Sandbox stays ON (unlike poke, which ships unsandboxed). The
  `network.server` / `network.client` / `assets.music.read-only` entitlements
  and MusicKit ride along from the target's `dixmix.entitlements` + capability.
