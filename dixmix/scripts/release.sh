#!/usr/bin/env bash
#
# scripts/release.sh — build a signed, notarized, stapled dixmix.dmg for the
# direct-download channel.
#
# dixmix IS sandboxed (App Sandbox stays ON) and uses the Hardened Runtime,
# signed with a Developer ID Application identity. Because it uses MusicKit, a
# Developer-ID distribution build also needs a Developer ID provisioning profile
# for com.oldsalt.dixmix that carries the MusicKit App Service — see RELEASING.md.
#
# Env:
#   TEAM_ID          Apple Developer team id           (required)
#   SIGN_ID          "Developer ID Application: … (TEAMID)"   (required)
#   NOTARY_PROFILE   notarytool keychain profile name         (required)
#   PROVISIONING_PROFILE_SPECIFIER   Dev ID profile name for com.oldsalt.dixmix
#                    (optional but REQUIRED for MusicKit — see RELEASING.md)
#
# Usage:  TEAM_ID=ABCDE12345 SIGN_ID="Developer ID Application: …" \
#         NOTARY_PROFILE=dixmix-notary ./scripts/release.sh
#
# Do not run in CI without the signing identity + notary creds present.

set -euo pipefail

# ─── Inputs ────────────────────────────────────────────────────────────
TEAM_ID="${TEAM_ID:?set TEAM_ID to your Apple Developer team id}"
: "${SIGN_ID:?set SIGN_ID to your 'Developer ID Application: … (TEAMID)' identity}"
: "${NOTARY_PROFILE:?set NOTARY_PROFILE to your notarytool keychain profile (see RELEASING.md)}"
PROVISIONING_PROFILE_SPECIFIER="${PROVISIONING_PROFILE_SPECIFIER:-}"

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$PROJECT_DIR/dixmix.xcodeproj"
SCHEME="dixmix"
BUNDLE_ID="com.oldsalt.dixmix"
APP_NAME="dixmix"

BUILD="$PROJECT_DIR/build/release"
ARCHIVE="$BUILD/dixmix.xcarchive"
EXPORT="$BUILD/export"
STAGE="$BUILD/dmg-stage"
ARTIFACTS="$BUILD/artifacts"
APP="$EXPORT/$APP_NAME.app"

VERSION="$(grep -m1 'MARKETING_VERSION' "$PROJECT/project.pbxproj" \
  | sed 's/.*= //;s/;//' | tr -d '[:space:]')"
VERSION="${VERSION:-0.1.0}"
DMG="$ARTIFACTS/dixmix-${VERSION}.dmg"

step() { printf "\n\033[1;36m▶ %s\033[0m\n" "$*"; }
fail() { printf "\033[1;31m✗ %s\033[0m\n" "$*" >&2; exit 1; }

# ─── Preflight ─────────────────────────────────────────────────────────
step "Preflight"

_IDS="$(security find-identity -v || true)"
grep -q "Developer ID Application" <<<"$_IDS" \
  || fail "No 'Developer ID Application' certificate in the keychain. Add via Xcode → Settings → Accounts → Manage Certificates → +."

xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
  || fail "notarytool profile '$NOTARY_PROFILE' not found. Create it with 'xcrun notarytool store-credentials' — see RELEASING.md."

if [ -z "$PROVISIONING_PROFILE_SPECIFIER" ]; then
  printf "\033[1;33m! PROVISIONING_PROFILE_SPECIFIER unset — a MusicKit Developer-ID build needs a provisioning profile (see RELEASING.md). Continuing; the export may fail if MusicKit entitlements can't be satisfied.\033[0m\n" >&2
fi

# ─── Clean ─────────────────────────────────────────────────────────────
step "Cleaning $BUILD"
rm -rf "$BUILD"
mkdir -p "$ARTIFACTS" "$STAGE"

# ─── Archive (Release, hardened runtime ON, sandbox ON, manual Dev ID) ─
step "Archiving dixmix $VERSION"
archive_args=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -configuration Release
  -destination 'generic/platform=macOS'
  -archivePath "$ARCHIVE"
  archive
  DEVELOPMENT_TEAM="$TEAM_ID"
  CODE_SIGN_STYLE=Manual
  CODE_SIGN_IDENTITY="$SIGN_ID"
  ENABLE_HARDENED_RUNTIME=YES
)
if [ -n "$PROVISIONING_PROFILE_SPECIFIER" ]; then
  archive_args+=( PROVISIONING_PROFILE_SPECIFIER="$PROVISIONING_PROFILE_SPECIFIER" )
fi
xcodebuild "${archive_args[@]}"

# ─── Export (developer-id, manual signing) ─────────────────────────────
step "Writing ExportOptions.plist"
PROFILE_BLOCK=""
if [ -n "$PROVISIONING_PROFILE_SPECIFIER" ]; then
  PROFILE_BLOCK="<key>provisioningProfiles</key>
  <dict><key>${BUNDLE_ID}</key><string>${PROVISIONING_PROFILE_SPECIFIER}</string></dict>"
fi
cat > "$BUILD/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>${TEAM_ID}</string>
  ${PROFILE_BLOCK}
</dict>
</plist>
PLIST

step "Exporting Developer-ID-signed app"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$BUILD/ExportOptions.plist"

[ -d "$APP" ] || fail "Exported app not found at $APP"

# ─── Verify signature + hardened runtime ───────────────────────────────
step "Verifying signature & Hardened Runtime"
codesign --verify --strict --deep "$APP"
RT_INFO="$(codesign -dvv "$APP" 2>&1 || true)"
grep -q "(runtime)" <<<"$RT_INFO" \
  || fail "Hardened Runtime not enabled on the .app — notarization will reject it."

# ─── Build the DMG ─────────────────────────────────────────────────────
step "Building DMG"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "dixmix $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"

step "Signing DMG"
codesign --sign "$SIGN_ID" --timestamp "$DMG"

# ─── Notarize + staple (app + dmg) ─────────────────────────────────────
step "Notarizing (this waits for Apple; typically 2–10 min)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait

step "Stapling app + dmg"
xcrun stapler staple "$APP"
xcrun stapler staple "$DMG"

# ─── Gatekeeper assertion ──────────────────────────────────────────────
step "Gatekeeper acceptance check"
spctl -a -vvv --type execute "$APP"

# ─── Checksums ─────────────────────────────────────────────────────────
step "Computing SHA256SUMS"
( cd "$ARTIFACTS" && shasum -a 256 *.dmg > SHA256SUMS )

cat <<EOF

────────────────────────────────────────────────────────────────────────
✓ Release artifacts:
    $DMG
    $ARTIFACTS/SHA256SUMS
────────────────────────────────────────────────────────────────────────
EOF
