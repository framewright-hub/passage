# The Passage contract

Passage runs on macOS today and is planned for iPad and Android. The iPad app shares the Swift core
(`Sources/PassageCore`, see [ADR 0001](../docs/adr/0001-passage-core.md)); the Android app is written in Kotlin.
What keeps the apps in step is this folder: the formats they share and a set of golden tests every app runs.

| File | What it fixes |
|---|---|
| [index.md](index.md) | The search index: SQLite schema, passages, vectors, ranking and how ties are broken |
| [citations.md](citations.md) | Citation formats and where the reference tests live |
| [links.md](links.md) | `passage://` links |
| [study.md](study.md) | `study.json`: reading list and literature matrix |
| [drafts.md](drafts.md) | Drafts: files, paper details, citations, the hand-in check, export |
| [reminders.md](reminders.md) | Reading due dates and draft deadlines in Reminders and Calendar |
| [ai.md](ai.md) | The AI helper: what is sent, to whom, with what permission, and how answers are read |
| [tokens.json](tokens.json) | Brand colours and reading surfaces |
| [golden/queries.txt](golden/queries.txt) | 20 searches in a student's own words |
| [golden/expected.json](golden/expected.json) | What the macOS build returns for them on the sample library, plus `check` findings and the BibTeX export |

## Golden tests

```bash
swift build -c release && ./scripts/golden.sh
```

The script builds the sample library from `sample/source`, indexes it with the bundled model in a temporary folder,
runs every query, checks both sample drafts and exports the library, and compares the result with
`golden/expected.json`. It never touches the student's own index or settings.

`expected.json` records what Passage does, not what it should ideally do. Two queries find a weaker passage
than a reader would pick: "the interrogator plays down how serious the crime is" ranks the competency paper
above the minimization study, and "what my supervisor said about the dissertation timeline" ranks
*Dissertation ideas* above the supervision notes. Improving search is a change to the contract: make it on
macOS, run `./scripts/golden.sh --update`, and say so in the changelog, so the other apps follow.

An app on another platform passes when, for the same sample library:

- the best passage of each query is the same work and page (at least 18 of 20 while porting, 20 of 20 to ship);
- `check` reports the same findings for both drafts;
- the reference export has the same entries and fields.
