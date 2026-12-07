# study.json

Source of truth: `StudyEntry` in `Sources/PassageCore/StudyEntry.swift`, shared by the Mac and the iPad (the iPad reads and writes the file with `StudyBook` in the same file). The file sits in the app's support folder
(`~/Library/Application Support/Passage/study.json` on macOS) and holds one entry per citation key.

```json
{
  "ortega2023confidence": {
    "status": "done",
    "due": 786240000,
    "sample": "412 witnesses in real lineups, three police departments",
    "method": "Field study, double-blind lineups",
    "findings": "High initial confidence correct in 91 percent of cases",
    "notes": "",
    "aiFilled": false
  }
}
```

| Field | Values |
|---|---|
| `status` | `none`, `toRead`, `reading`, `done` |
| `due` | optional; Foundation's default `Date` encoding, seconds since 1 January 2001 UTC |
| `sample`, `method`, `findings`, `notes` | text of the literature matrix row |
| `aiFilled` | true while the row holds text the AI helper proposed and the student has not edited |

Readers ignore keys they do not know, so a later version can add fields.

Planned (phase 2 of the mobile plan, not in any app yet): an optional shared folder in the student's own cloud
storage holding `study.json` and the drafts, so the Mac and a tablet see the same reading list. That needs a
modification time per entry to merge edits; it will be added here before any app writes it.
