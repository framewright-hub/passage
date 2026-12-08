# Contributing

Thank you for helping with Passage.

## Reporting a problem

Open an issue and include:

- the Passage version (Settings → About) and your macOS version,
- where your library comes from: Zotero, a folder of PDFs, notes or the sample library,
- what you did, what you expected and what happened.

If the problem shows with the sample library, say so: it makes the report easy to repeat.
Please do not attach papers you are not allowed to share.

## Building

Command Line Tools are enough, Xcode is not required.

```bash
./scripts/fetch-model.sh
```

```bash
./scripts/build-app.sh --install
```

`fetch-model.sh` downloads the search model once (about 127 MB) into `models/`. Run `./scripts/setup-signing.sh`
once so the Accessibility permission (used only by automatic paste) survives your rebuilds.

Useful checks before a pull request:

```bash
build/app.noindex/Passage.app/Contents/MacOS/Passage apa-selftest
```

```bash
build/app.noindex/Passage.app/Contents/MacOS/Passage security-selftest
```

```bash
build/app.noindex/Passage.app/Contents/MacOS/Passage comfort-selftest
```

```bash
build/app.noindex/Passage.app/Contents/MacOS/Passage sources-selftest
build/app.noindex/Passage.app/Contents/MacOS/Passage insight-selftest
```

```bash
./scripts/check-core.sh
```

```bash
./scripts/golden.sh
```

`Sources/PassageCore` is shared with the iPad app, so it must not import AppKit, SwiftUI or anything from
`Sources/passage`; `check-core.sh` checks that. `golden.sh` compares search, checks and the reference export
on the sample library with `spec/golden/expected.json`. See [spec/README.md](spec/README.md).

To report a security problem, see [SECURITY.md](SECURITY.md).

The app can open on a given screen, which helps to show a visual change in a pull request:

```bash
PASSAGE_WINDOW_SECTION=dashboard PASSAGE_WINDOW_SIZE=1440x900 build/app.noindex/Passage.app/Contents/MacOS/Passage
```

Other values: `highlights`, `notes`, `reading`, `matrix`, `drafts` (with `PASSAGE_DRAFT_MODE=text` or `visual`),
`settings`. `PASSAGE_WINDOW_QUERY="..."` opens Search with a query. `PASSAGE_SUPPORT_DIR` and
`PASSAGE_DRAFTS_DIR` point the app at other folders, so a test does not touch your own library.

## The sample library

The sample papers, notes and drafts are plain text in `sample/source`. The build turns them into PDFs,
a scanned PDF, Word notes and a BibTeX file. Everything in it must stay fictional and say so.
When you change it, raise `SampleLibrary.version` so people who already use the sample get the new files.

## Code notes

- Swift 5 mode, SwiftPM, no Xcode project, no dependencies besides the system frameworks and SQLite.
- No `@State`: the compiler in Command Line Tools lacks the SwiftUI macro plugin. Local view state lives in
  `Box<T>` held by `@StateObject`.
- The interface and the code are in English.
- `#if APPSTORE` marks what the sandboxed variant leaves out (self update, command line AI tools, automatic paste).
- Keep changes focused; one topic per pull request.

## Licence of contributions

By sending a pull request you agree that your contribution is licensed under the Apache License 2.0, like the rest of the project.
