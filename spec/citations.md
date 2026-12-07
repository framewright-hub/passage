# Citations

Source of truth: `Citation` in `Sources/PassageCore/Search.swift`, `References.swift`, `Manuscript.swift`, `Latex.swift`.

| Format | Example |
|---|---|
| APA 7 parenthetical | (Smith & Lee, 2021, p. 5) |
| APA 7 narrative | Smith and Lee (2021, p. 5) |
| Pandoc | [@smith2021, p. 5] |
| LaTeX | \cite[p.~5]{smith2021} |

Rules the tests cover: one, two and three or more authors (et al.), no date (n.d.), no author (short title in
quotation marks), page ranges with an en dash and pp., quotes of 40 words or more as block quotes without
quotation marks, and 2020a and 2020b for two works by the same authors in the same year.

A result from the student's own notes is not a source: the apps copy the note text as it is and show
"your note" as its citation; the command line prints `[your note]`.

Citation keys follow the Better BibTeX default when none is stored: first author's family name, year, first
title word that is not a stop word (`ortega2023initial`).

Tests:

- `passage apa-selftest`: 11 cases of in-text citations and quotes.
- `golden/expected.json`: the citation text of 60 search results and the full BibTeX export of the sample library.

Drafts are Markdown with Pandoc citations (`[@key, p. 5]`, `[@a; @b]`, `@key [p. 5]`), so the same file
works in every app and with Pandoc, Quarto or Zettlr.
