#!/bin/zsh
# Signs the App Store variant and packs it for upload. Needs an Apple Developer Program membership:
#   APPLE_APP_IDENTITY        "Apple Distribution: <Name> (<TEAMID>)"            (or "3rd Party Mac Developer Application: ...")
#   APPLE_INSTALLER_IDENTITY  "3rd Party Mac Developer Installer: <Name> (<TEAMID>)"
#   APPLE_PROFILE             path to the Mac App Store provisioning profile for cloud.framewright.passage
#   APPLE_TEAM_ID             the 10 character team id
# Output: dist/Passage-<version>-AppStore.pkg, uploaded with Transporter or `xcrun altool` (both come with Xcode).
# Not run yet: no account exists. Everything it needs from the code side is in place.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APPLE_APP_IDENTITY:?set APPLE_APP_IDENTITY}" "${APPLE_INSTALLER_IDENTITY:?set APPLE_INSTALLER_IDENTITY}"
: "${APPLE_PROFILE:?set APPLE_PROFILE}" "${APPLE_TEAM_ID:?set APPLE_TEAM_ID}"
VERSION="$(tr -d ' \n' < VERSION)"
PASSAGE_RELEASE_ID=1 ./scripts/build-app.sh --appstore
APP=build/app.noindex/appstore/Passage.app
cp "$APPLE_PROFILE" "$APP/Contents/embedded.provisionprofile"
# the signed entitlements must also name the team and the app id
ENT="$(mktemp).entitlements"
cp packaging/Passage-AppStore.entitlements "$ENT"
/usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $APPLE_TEAM_ID.cloud.framewright.passage" "$ENT"
/usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $APPLE_TEAM_ID" "$ENT"
xattr -cr "$APP"
codesign --force --options runtime --entitlements "$ENT" --sign "$APPLE_APP_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
mkdir -p dist
productbuild --component "$APP" /Applications --sign "$APPLE_INSTALLER_IDENTITY" "dist/Passage-$VERSION-AppStore.pkg"
echo "Packed dist/Passage-$VERSION-AppStore.pkg"
