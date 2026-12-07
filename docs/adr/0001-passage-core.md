# ADR 0001: PassageCore, the shared core for macOS and iPad

**Status:** Accepted for the iPad work (branch `feature/passage-core`)
**Date:** 2026-12-07
**Deciders:** Framewright

## Context

Passage is a macOS app built with SwiftPM from one executable target, without Xcode. The next platform is the iPad,
followed by Android. Of the 40 Swift files, 23 import AppKit, but the parts that make Passage what it is (index,
search model, text extraction, citations, reference lists, checks, LaTeX, links) use Foundation, PDFKit, Vision,
NaturalLanguage, Accelerate and SQLite, all of which iPadOS has. A typecheck of those files alone showed that only
two things tied them to the Mac app: `Checker.swift` held a SwiftUI view, and `Checker` used `Manuscript`, which
lived inside the drafts UI file. Inside the core, AppKit was used in four places: rendering a page for text
recognition, reading Word files through the text system, security-scoped bookmarks, and drawing the APA paper as PDF.

Constraints: the Mac app must behave exactly as before; the build must stay a plain `swift build` with Command Line
Tools; the public repository should not grow a second copy of the core.

## Decision

Move the platform-neutral files to `Sources/PassageCore` and keep the Mac app in `Sources/passage`. Both folders
still compile into one SwiftPM module for macOS (`sources: ["PassageCore", "passage"]`). The iPad app compiles the
`PassageCore` folder into its own target. Platform types are confined to `Platform.swift` (fonts, colours, drawing
context, bookmark options), with `#if canImport(AppKit)` branches in `Extract.swift` and `Manuscript.swift`.
`scripts/check-core.sh` typechecks the core on its own for macOS, and for the iOS Simulator SDK when Xcode is
installed, and fails if a UI framework is imported into it.

Android does not share code; it shares the contract in `spec/` and passes the golden tests in `spec/golden`.

## Options considered

### A: Source folder compiled into each app (chosen)

| Dimension | Assessment |
|---|---|
| Complexity | Low: files move, no access modifiers change |
| Risk to the Mac app | Lowest: same module, same code paths; outputs compared byte for byte with 0.4.3 |
| Boundary enforcement | By script (`check-core.sh`), not by the compiler during a normal build |

**Pros:** no `public` annotations across about 3,000 lines; the Mac build and release scripts are unchanged.
**Cons:** a careless import into the core is caught by the check script, not by `swift build`.

### B: Library target `PassageCore` imported by both apps

| Dimension | Assessment |
|---|---|
| Complexity | Medium to high: every type and member the apps use needs `public` or `package` access |
| Risk to the Mac app | Medium: a large mechanical diff in code that just passed a security review |
| Boundary enforcement | By the compiler |

**Pros:** the compiler enforces the boundary; whole-module optimisation per library.
**Cons:** hundreds of access changes for no user-visible gain today.

### C: Rewrite the core per platform

Rejected for the iPad: the core already runs on iPadOS frameworks. Used for Android, where Swift is not the
platform language and the core is small enough to port against golden tests.

## Trade-off analysis

Option A buys a working iPad core now with the least change to an app that people use. Option B remains open: the
folder is already the library's shape, so turning it into a target later is mechanical. Revisit when a third Swift
consumer appears or when the check script misses a regression.

## Consequences

- Easier: building the iPad app on the same index, search and citation code; comparing behaviour across apps.
- Harder: contributors must keep AppKit, SwiftUI and app types out of `Sources/PassageCore` (`check-core.sh` tells them).
- On iPadOS, Word (.docx) and OpenDocument (.odt) notes are read by Passage's own reader (`WordReader.swift`, ZIP and
  XML), RTF by the system; old binary Word (.doc) is not read there.
- A related fix shipped with this change: search results with equal scores are now ordered by chunk id. Before, their
  order depended on hash seeding and changed between runs, which the golden tests exposed.

## Action items

1. [x] Move the core, add `Platform.swift`, `check-core.sh`, `spec/` and `golden.sh`.
2. [x] Compare the Mac build with 0.4.3: selftests, search, check, render, LaTeX and BibTeX on the sample library.
3. [x] With Xcode installed: run `check-core.sh` for iPadOS and fix what it reports (it passed without changes).
4. [ ] Add `check-core.sh` and `golden.sh` to CI.
5. [x] A `.docx` reader in the core for iPadOS (`WordReader.swift`); it gives the same text as macOS on the sample notes
   and 42 other files. Android needs its own, built to the same rule.
6. [x] `PassageLocator` (finding a passage on a PDF page) moved into the core, so the iPad marks passages as the Mac does.

## Addendum, 7 December 2026: `Sources/PassageApple`

Reminders and Calendar sync came to the iPad. Its EventKit code (`AppleTasks`) is the same on both Apple apps, but
EventKit stays out of the core: the core is what the Android app reimplements against `spec/`, and `check-core.sh`
keeps SwiftUI, Combine, EventKit and UserNotifications out of it. So Apple-only code that both apps
share goes into `Sources/PassageApple`, compiled the same way as the core: into the Mac module
(`sources: ["PassageCore", "PassageApple", "passage"]`) and into the iPad target. The rules of the sync stay in the
core (`TaskSync`), with the item titles and notes, so they are tested without EventKit.
