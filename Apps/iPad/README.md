# Passage for iPad (alpha, in progress)

The iPad app compiles the shared core in `Sources/PassageCore` ([ADR 0001](../../docs/adr/0001-passage-core.md))
with the views in `PassageMobile/`. The design is in [DESIGN.md](DESIGN.md).

## Status

| Part | State |
|---|---|
| Library model (folders, index on the device, search, copy, Copied) | Done; runs on macOS against the golden queries (`./scripts/check-ipad.sh --run`, 20 of 20) |
| Views: setup, sidebar, search, results, passage card, PDF page, documents, Copied, Settings | Built with Xcode 27.2 and run in the iPad (A16) simulator, iOS 27.2, portrait and landscape |
| Flow in the simulator | Sample library indexed on the device (12 documents, 115 passages, the scanned paper read with text recognition), search, passage marked on its page, copy as on the Mac, Copied kept across launches |
| Settings | Appearance (light or dark, the default and four premium styles, text size, reading surface, line spacing, reading font, list density, live preview), Citations (APA 7, Pandoc, LaTeX), Library (folders, counts, update, rebuild), Privacy, About. Same keys and style colours as the Mac |
| Integrations | passage:// links (open a paper on a printed page, search; Copy Link on passages and papers), Shortcuts and Siri (Find in Passage opens a search; Quote from Passage returns a quote with its citation without opening the app), full APA references from BibTeX files, literature notes for Obsidian in the Mac's format. Not on iPad: Zotero's database, the MCP server, automatic paste |
| Real iPad | Installed on an iPad Air (M3) with a personal development team; the sample library indexes on the device |
| Word notes | .docx and .odt through Passage's own reader (the same paragraphs as macOS's text system, checked by `check-ipad.sh --run`), .rtf through the system. Old binary .doc is not read on iPad; the status line says how many and to save them as .docx |
| Index paths | When the app's folders move (update, reinstall) or a chosen folder comes back at a new path, the index follows them instead of reading the papers again (spec/index.md, Paths). Checked by `check-ipad.sh --run` and in the simulator |
| Plan | Dashboard over the full width beside the sidebar (counts, reading progress, what is due, matrix progress, last copied), Reading List (status, due date, notification at 9:00 on the due day, overdue in red), Literature Matrix (sample, method, findings, notes per paper; CSV export). Same study.json format as the Mac (spec/study.md); the sample library comes with a sample plan. Checked by `check-ipad.sh --run` and in the simulator |
| Drafts | Markdown drafts in Files, On My iPad, Passage, Drafts: editor with Insert (paper details, headings, lists, quotes, bold, italic), Cite and Quote from a search of the library, APA 7 preview, word goal and deadline, Check before handing in (the same findings as the Mac, checked against the golden file), export as PDF, Word (.docx, written by `WordWriter` in PassageCore), LaTeX for Overleaf or Markdown through the share sheet. The sample library comes with its two sample drafts. Not on iPad: Word import, the visual editor (spec/drafts.md). Checked by `check-ipad.sh --run` and in the simulator |
| Reminders and Calendar | Reading due dates and draft deadlines as reminders in a Passage list, draft deadlines as all-day events; ticking off a reading reminder marks the paper as read. The same EventKit code as the Mac (`Sources/PassageApple`), and items the Mac made on the same Apple account are taken over, not made twice (spec/reminders.md). Checked by `check-ipad.sh --run` (the items) and in the simulator (Reminders app) |
| AI helper | Ask Your Library (answers only from the passages search found, with numbered sources that open on their page) and Fill with AI in the literature matrix. Apple Intelligence on the iPad or an API key (OpenAI, Anthropic, DeepSeek, OpenRouter, Gemini, Groq, Mistral, a custom server); keys in the Keychain; the app asks before it sends anything off the iPad (spec/ai.md). Checked by `check-ipad.sh --run` (prompts, no network) and in the simulator against a local mock server; not yet with a real provider or with Apple Intelligence on a device |
| Find Online | Under an incomplete reference: what is missing and Find Online, which asks Crossref after asking you (or without asking, if allowed in Settings, Library). The details found are kept beside the library in the Mac's file and format; the .bib is never changed. Checked in the simulator with a real Crossref query |

## Checks

```bash
./scripts/check-ipad.sh --run
```

## Build (with Xcode)

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The search model comes from
`./scripts/fetch-model.sh`, as for the Mac.

```bash
./scripts/prepare-ipad-resources.sh
```

```bash
cd Apps/iPad && xcodegen generate && open PassageMobile.xcodeproj
```

Choose an iPad simulator and run. To run it on your own iPad, pick your team under Signing & Capabilities in Xcode.
A free Apple ID works: the app then runs on your iPad for 7 days and needs building again after that. There is no
download of the iPad app; that needs the App Store or TestFlight. `./scripts/check-ipad.sh` then typechecks against the iOS Simulator SDK
instead of the macOS stand-ins, and `./scripts/check-core.sh` checks the core for iPadOS too.

## Notes for contributors

- `MobilePlatform.swift` is the only file that touches UIKit. Its `#else` branch exists only so the app can be
  typechecked with Command Line Tools; it is never shipped.
- View state uses `Box` with `@StateObject` instead of `@State`, as the Mac app does: Command Line Tools have no
  SwiftUI macro plugin.
- Search runs on a serial queue off the main thread; only the latest query's results are shown.
