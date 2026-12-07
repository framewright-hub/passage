#!/bin/zsh
# Checks the iPad app (Apps/iPad/PassageMobile) with PassageCore.
#
#   ./scripts/check-ipad.sh         typecheck
#   ./scripts/check-ipad.sh --run   typecheck, then run the library model on this Mac: index the sample library,
#                                   run the golden queries, copy a quote (Apps/iPad/Tests/LibrarySmoke.swift)
#
# With Xcode installed the typecheck uses the iOS Simulator SDK. Without it, it uses the macOS SDK, where
# MobilePlatform.swift supplies stand-ins for the few UIKit pieces: that catches most mistakes in the shared
# views and the library model, but not iOS-only API use.
set -euo pipefail
cd "$(dirname "$0")/.."
FILES=(Sources/PassageCore/*.swift Sources/PassageApple/*.swift Apps/iPad/PassageMobile/*.swift)
MAC_SDK=$(xcrun --show-sdk-path --sdk macosx)

if IOS_SDK=$(xcrun --show-sdk-path --sdk iphonesimulator 2>/dev/null); then
  swiftc -typecheck -parse-as-library -sdk "$IOS_SDK" -target arm64-apple-ios17.0-simulator "${FILES[@]}"
  echo "iPad app (iOS Simulator SDK): ok"
else
  swiftc -typecheck -parse-as-library -sdk "$MAC_SDK" -target arm64-apple-macos14 "${FILES[@]}"
  echo "iPad app (macOS SDK with stand-ins; install Xcode for the real check): ok"
fi

[[ "${1:-}" == "--run" ]] || exit 0
[[ -f models/bge-small-en-v1.5/weights.bin ]] || { echo "no model; run ./scripts/fetch-model.sh" >&2; exit 1; }
[[ -x .build/release/passage ]] || { echo "no .build/release/passage; run: swift build -c release" >&2; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
swiftc -O -parse-as-library -sdk "$MAC_SDK" -target arm64-apple-macos14 -lsqlite3 -o "$WORK/LibrarySmoke" \
  Sources/PassageCore/*.swift Apps/iPad/PassageMobile/MobileLibrary.swift Apps/iPad/PassageMobile/MobilePlatform.swift \
  Apps/iPad/PassageMobile/MobileIntegrations.swift Apps/iPad/PassageMobile/MobileStudy.swift Apps/iPad/PassageMobile/MobileDrafts.swift \
  Apps/iPad/PassageMobile/MobileTasks.swift Apps/iPad/PassageMobile/MobileAssistant.swift Apps/iPad/PassageMobile/MobileLookup.swift \
  Sources/PassageApple/*.swift \
  Apps/iPad/Tests/LibrarySmoke.swift
.build/release/passage make-sample sample/source "$WORK" >/dev/null
PASSAGE_MODEL="$PWD/models/bge-small-en-v1.5" "$WORK/LibrarySmoke" "$WORK/Passage Sample Library" "$WORK/support"
