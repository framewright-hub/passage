#!/bin/zsh
# Builds build/app.noindex/Passage.app: the menu bar app with the bge-small model inside.
# The same binary still works as the command line tool: build/app.noindex/Passage.app/Contents/MacOS/Passage search "..."
# The .noindex folder keeps Spotlight and Launchpad from listing the build next to the installed app,
# and the build is removed from Launch Services, so passage:// links and the app id open /Applications/Passage.app.
set -euo pipefail
cd "$(dirname "$0")/.."

MODEL=models/bge-small-en-v1.5
if [[ ! -f $MODEL/weights.bin ]]; then
  echo "Missing $MODEL/weights.bin. Run ./scripts/fetch-model.sh first (downloads the search model, about 127 MB)." >&2
  exit 1
fi

# --appstore: the Mac App Store variant (App Sandbox, no self-updater, no command line AI tools, no auto-paste).
# It is signed ad hoc with the sandbox entitlements so the sandbox can be tested on this Mac; a real
# submission is signed and packed by scripts/package-appstore.sh once an Apple Developer account exists.
FLAVOR=direct
[[ "${1:-}" == "--appstore" ]] && FLAVOR=appstore
if [[ $FLAVOR == appstore ]]; then
  swift build -c release --build-path .build-appstore -Xswiftc -DAPPSTORE 2>&1 | grep -E "error|Build complete" || true
  BIN=.build-appstore/release/passage
else
  swift build -c release 2>&1 | grep -E "error|Build complete" || true
  BIN=.build/release/passage
fi
[[ -x $BIN ]] || { echo "build failed" >&2; exit 1; }

VERSION="$(tr -d ' \n' < VERSION)"
# public half of the update signing key (scripts/update-key.swift); empty in development builds
UPDATE_KEY="$( [[ -f packaging/update-key.pub ]] && tr -d ' \n' < packaging/update-key.pub || true )"
BUILD="$(date +%Y%m%d%H%M)"
OUT=build/app.noindex
APP=$OUT/Passage.app
BUNDLE_ID=cloud.framewright.passage
if [[ $FLAVOR == appstore ]]; then
  APP=$OUT/appstore/Passage.app
  # Local sandbox tests use their own identifier: with the real one, macOS moves the regular app's settings
  # into the sandbox container on first launch. package-appstore.sh sets PASSAGE_RELEASE_ID=1 for the real one.
  [[ "${PASSAGE_RELEASE_ID:-}" == "1" ]] || BUNDLE_ID=cloud.framewright.passage.sandboxtest
fi
rm -rf "$APP"
# builds made before the .noindex folder, so they stop showing up as extra copies of the app
rm -rf build/Passage.app build/appstore/Passage.app
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
unregister() { [[ -x $LSREGISTER ]] && "$LSREGISTER" -u "$APP" 2>/dev/null || true; }
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/model"
cp "$BIN" "$APP/Contents/MacOS/Passage"
# debug symbols hold the build machine's paths (home folder, project folders); the app does not need them
strip -S "$APP/Contents/MacOS/Passage"
cp packaging/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"

# Shortcuts, Siri and Spotlight actions (Sources/passage/Intents.swift): the system reads them from
# Metadata.appintents, which only Xcode's appintentsmetadataprocessor can make. Without Xcode the app is
# built as before, without the actions.
INTENTS_TOOL="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"
CONSTS=$(find "$(dirname "$(dirname "$BIN")")/out/Intermediates.noindex" -path "*/Release/passage-p.build/*" -name "*.swiftconstvalues" 2>/dev/null || true)
if [[ -n $INTENTS_TOOL && -n $CONSTS ]]; then
  LISTS="$(mktemp -d)"
  ls "$PWD"/Sources/PassageCore/*.swift "$PWD"/Sources/PassageApple/*.swift "$PWD"/Sources/passage/*.swift > "$LISTS/sources"
  for c in ${(f)CONSTS}; do realpath "$c"; done > "$LISTS/consts"
  XCODE_BUILD="$(xcodebuild -version 2>/dev/null | awk '/Build version/ { print $3 }')"
  "$INTENTS_TOOL" --output "$APP/Contents/Resources" --toolchain-dir "$(dirname "$(dirname "$(dirname "$INTENTS_TOOL")")")" \
    --module-name passage --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "${XCODE_BUILD:-unknown}" \
    --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
    --source-file-list "$LISTS/sources" --swift-const-vals-list "$LISTS/consts" --quiet-warnings 2>&1 \
    | grep -iE "error|warning" || true
  [[ -d "$APP/Contents/Resources/Metadata.appintents" ]] && echo "Shortcuts actions: Metadata.appintents added" \
    || echo "Shortcuts actions: metadata not made, the app works without them" >&2
else
  echo "Shortcuts actions skipped: needs Xcode (appintentsmetadataprocessor)" >&2
fi
# the fictional sample library, generated from sample/source by the app itself
rm -rf build/sample && "$BIN" make-sample sample/source build/sample >/dev/null
cp -R "build/sample/Passage Sample Library" "$APP/Contents/Resources/"
cp "$MODEL/weights.bin" "$MODEL/weights.json" "$MODEL/tokenizer.json" "$APP/Contents/Resources/model/"

# icons from the chosen brand set (design/brand/set-2)
BRAND=design/brand/set-2
cp "$BRAND/menubar-icon.png" "$APP/Contents/Resources/MenuBarIcon.png"
ICONSET="$(mktemp -d)/Passage.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BRAND/dock-icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$BRAND/dock-icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Passage.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Passage</string>
  <key>CFBundleDisplayName</key><string>Passage</string>
  <key>CFBundleExecutable</key><string>Passage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleIconFile</key><string>Passage</string>
  <key>PassageUpdateKey</key><string>$UPDATE_KEY</string>
  <key>NSHumanReadableCopyright</key><string>Passage by Framewright.</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSRemindersFullAccessUsageDescription</key><string>Passage puts your reading due dates and draft deadlines in a Reminders list, and marks a paper as read when you tick its reminder off. It changes only reminders it made.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Passage puts your draft deadlines in the calendar you choose and keeps them up to date. It changes only events it made.</string>
  <key>NSMicrophoneUsageDescription</key><string>Passage listens only while the microphone button in Search is on, so you can say what you remember instead of typing it. Off until you turn on Voice search in Settings.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Passage turns what you say into a search question. It uses speech recognition on your Mac and refuses languages that would need Apple's servers.</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Find Passage in Passage</string></dict>
      <key>NSMessage</key><string>findPassage</string>
      <key>NSPortName</key><string>Passage</string>
      <key>NSSendTypes</key><array><string>NSStringPboardType</string></array>
    </dict>
  </array>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>cloud.framewright.passage.link</string>
      <key>CFBundleURLSchemes</key><array><string>passage</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Sign with the local identity when it has been set up (scripts/setup-signing.sh): every build then has the
# same identity, so permissions survive rebuilds and the in-app updater accepts the next release.
# Without it the build is signed ad hoc, and in-app updates refuse to install (nothing is changed).
# Both run with the Hardened Runtime (--options runtime). The bundle holds one executable and no nested code,
# so --deep (deprecated for signing) is not used; anything nested later must be signed on its own first.
if [[ $FLAVOR == appstore ]]; then
  xattr -cr "$APP"   # App Store Connect rejects files with the quarantine attribute
  codesign --force --options runtime --entitlements packaging/Passage-AppStore.entitlements --sign - "$APP" >/dev/null
  echo "Built $APP (App Store variant $VERSION, sandboxed, ad hoc signed for local testing)"
  unregister
  exit 0
fi
SIGN_KEYCHAIN="$HOME/Library/Keychains/passage-signing.keychain-db"
SIGN_PW="$HOME/.config/passage/signing-keychain-password"
if [[ -f "$SIGN_KEYCHAIN" && -f "$SIGN_PW" ]]; then
  security unlock-keychain -p "$(cat "$SIGN_PW")" "$SIGN_KEYCHAIN"
  codesign --force --options runtime --entitlements packaging/Passage-Direct.entitlements --keychain "$SIGN_KEYCHAIN" --sign "Passage Local Signing" "$APP" >/dev/null
  echo "Signed with Passage Local Signing"
else
  codesign --force --options runtime --entitlements packaging/Passage-Direct.entitlements --sign - "$APP" >/dev/null
  echo "Signed ad hoc (run scripts/setup-signing.sh once for a stable identity)"
fi
echo "Built $APP ($VERSION, build $BUILD, $(du -sh "$APP" | cut -f1))"
unregister

# --install: replace /Applications/Passage.app and start it (the MCP entries point there)
if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app id "cloud.framewright.passage"' 2>/dev/null || true
  for i in {1..20}; do pgrep -f "/Applications/Passage.app/Contents/MacOS/Passage$" >/dev/null || break; sleep 0.25; done
  rm -rf /Applications/Passage.app
  ditto "$APP" /Applications/Passage.app
  open /Applications/Passage.app
  echo "Installed /Applications/Passage.app"
fi
