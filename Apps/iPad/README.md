# Passage for iPad (alpha, in progress)

The iPad app compiles the shared core in `Sources/PassageCore` ([ADR 0001](../../docs/adr/0001-passage-core.md))
with the views in `PassageMobile/`. The design is in [DESIGN.md](DESIGN.md).

## Status

| Part | State |
|---|---|
| Library model (folders, index on the device, search, copy, Copied) | Done; runs on macOS against the golden queries (`./scripts/check-ipad.sh --run`, 20 of 20) |
| Views: setup, sidebar, search, results, passage card, PDF page, documents, Copied, Settings | Written; typechecked against the macOS SDK with stand-ins for UIKit |
| Build and run on iPad or the iOS Simulator | Not yet: needs Xcode, which is not installed on the build Mac |
| Word notes (.docx) | Skipped on iPad until Passage has its own reader |
| Reading list, matrix, dashboard, drafts, reminders, AI helper | Later milestones (M5, M6) |

## Checks

```bash
./scripts/check-ipad.sh --run
```

## Build (with Xcode)

```bash
./scripts/prepare-ipad-resources.sh
```

```bash
cd Apps/iPad && xcodegen generate && open PassageMobile.xcodeproj
```

Choose an iPad simulator and run. `./scripts/check-ipad.sh` then typechecks against the iOS Simulator SDK
instead of the macOS stand-ins, and `./scripts/check-core.sh` checks the core for iPadOS too.

## Notes for contributors

- `MobilePlatform.swift` is the only file that touches UIKit. Its `#else` branch exists only so the app can be
  typechecked with Command Line Tools; it is never shipped.
- View state uses `Box` with `@StateObject` instead of `@State`, as the Mac app does: Command Line Tools have no
  SwiftUI macro plugin.
- Search runs on a serial queue off the main thread; only the latest query's results are shown.
