#!/bin/zsh
# Checks that Sources/PassageCore builds on its own, without the Mac app around it:
# for macOS always, and for the iPad (iOS Simulator SDK) when Xcode is installed.
# A file in the core that reaches for AppKit, SwiftUI or a type of the Mac app fails here.
set -euo pipefail
cd "$(dirname "$0")/.."

CORE=(Sources/PassageCore/*.swift)
rc=0
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT

check() {
  local label=$1 sdk=$2 target=$3
  if swiftc -typecheck -sdk "$sdk" -target "$target" "${CORE[@]}" 2>"$LOG"; then
    echo "PassageCore $label: ok"
  else
    grep -E "error:" "$LOG" | sed -E "s|^$PWD/||" | sort -u
    echo "PassageCore $label: FAILED"
    rc=1
  fi
  : > "$LOG"
}

# AppKit and SwiftUI must stay out of the core (Platform.swift is the one place with platform types).
if grep -n -E '^import (SwiftUI|Combine|Carbon|EventKit|UserNotifications)' "${CORE[@]}"; then
  echo "PassageCore: UI frameworks imported above"; rc=1
fi
if grep -l -E '^import (AppKit|UIKit)' "${CORE[@]}" | grep -v -E 'Platform.swift|Extract.swift|Manuscript.swift'; then
  echo "PassageCore: AppKit or UIKit outside Platform.swift, Extract.swift and Manuscript.swift"; rc=1
fi

check "macOS" "$(xcrun --show-sdk-path --sdk macosx)" arm64-apple-macos14
if IOS_SDK=$(xcrun --show-sdk-path --sdk iphonesimulator 2>/dev/null); then
  check "iPadOS" "$IOS_SDK" arm64-apple-ios17.0-simulator
else
  echo "PassageCore iPadOS: skipped (no iOS SDK; install Xcode)"
fi
exit $rc
