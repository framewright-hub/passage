# Drafts

Source of truth: `DraftText` in `Sources/PassageCore/DraftText.swift` (files, paper details, citations for the
editor), `Manuscript` (APA 7 PDF), `Checker` (the hand-in check) and `Latex` (export for Overleaf), all in PassageCore
and shared by the Mac and the iPad.

## Files

A draft is a Markdown file (`.md` or `.markdown`) in the drafts folder. The list shows the newest first; the title is
the front matter's `title`, else the file name.

| Platform | Folder |
|---|---|
| macOS | a folder the student chose, else `~/Documents/Passage Drafts` |
| iPadOS | `Drafts` in the app's documents (Files, On My iPad, Passage, Drafts) |
| both, for tests | `PASSAGE_DRAFTS_DIR` |

A new draft is `Untitled.md`, then `Untitled 2.md` and so on, with the paper details of an APA 7 student paper, a word
goal of 5000 and a deadline in 30 days.

## Front matter

```markdown
---
title: What Jurors Are Told About Eyewitness Evidence
author: Sample Student
affiliation: Department of Psychology, Sample University
course: PSY 791: Seminar in Forensic Psychology
instructor: Dr. Example
date: 7 December 2026
target: 1200
deadline: 2026-12-13
---
```

`title`, `author`, `affiliation`, `course`, `instructor` and `date` make the title page. `target` is the word goal,
`deadline` a `YYYY-MM-DD` date. Words are counted in the body without headings and citations.

## Citations

Pandoc form, so the same file works with Pandoc, Quarto and Zettlr: `[@key, p. 5]` parenthetical, `[@a; @b]` several
works, `@key` or `@key [p. 5]` narrative. Cite inserts `[@key, p. N]`; Quote inserts a short quote inline in curly
quotes, or 40 words and more as a block quote (`> text [@key, p. N]`, APA 7, 8.27).

## Check

`Checker.run` reports, most serious first: unknown citation keys, incomplete references, quotes without a page, quotes
that are not word for word in the cited PDF, quotes on another page than cited, and verified quotes. A finding with an
`anchor` takes the writer to that place in the draft. Each finding prints as one line (`DraftText.line`):

```
FIX  Unknown citation @smith2020jurors | No work in your library or .bib files has this key. | at: @smith2020jurors
```

The golden test (`spec/golden/expected.json`, key `check`) holds these lines for both sample drafts; the command line
(`passage check`) and the iPad (`check-ipad.sh --run`) must print the same.

## Sample drafts

The sample library carries two drafts with `{{today}}` (long date) and `{{in:N}}` (`YYYY-MM-DD`, N days ahead), filled in
when they are copied (`DraftText.fillSample`). A draft of the student's own with the same name is never replaced.

## Export

| Format | macOS | iPadOS |
|---|---|---|
| PDF, APA 7 | yes | yes, share sheet |
| LaTeX for Overleaf (zip with `main.tex` and `references.bib`) | yes | yes, share sheet |
| Word (.docx) | yes, written by macOS | no: iPadOS cannot write Office Open XML |
| Markdown | the file itself | the file itself, share sheet |
