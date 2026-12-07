# passage:// links

Source of truth: `Sources/PassageCore/Links.swift`.

| Link | What it does |
|---|---|
| `passage://open?key=smith2021&page=5` | Opens the paper on the page cited as 5 (page optional) |
| `passage://search?q=social%20support` | Runs that search (the query is cut at 500 characters) |
| `passage://add-reading?key=smith2021&due=2026-12-20` | Puts the paper on the reading list (due date optional, `YYYY-MM-DD`) |

Rules every app keeps:

- The action is the host (`passage://open?...`) or the path (`passage:open?...`), case-insensitive.
- A link only opens, searches or changes the reading list. It never names a file path, deletes or sends anything.
- A missing `key` or `q` makes the link invalid. A `due` that is not a valid `YYYY-MM-DD` date makes it invalid
  instead of being ignored.
- An unknown action does nothing.

The iPad app opens `open` and `search` links as the Mac does; `add-reading` answers that the reading list is not on the
iPad yet. On iPadOS the scheme is declared in the app's Info.plist; on Android with an intent filter for the `passage` scheme.
