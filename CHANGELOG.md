# Changelog

## 0.3.0

- passage:// links: open a paper on a given page, run a search or add a paper to the reading list from Obsidian, Word, Calendar, Reminders or the Open URLs action in Shortcuts. A link button next to each passage and paper copies one.
- The document list scrolls to a paper opened from outside it.
- LaTeX and Overleaf: Export, LaTeX for Overleaf saves a zip with main.tex (apa7 class, biblatex-apa, Biber) and references.bib with the cited works; Pandoc citations become \parencite, \parencites, \parencite* and \textcite. The library exports as one .bib file, once or kept up to date in a chosen file (a .bib file Passage reads itself is refused). New commands: passage latex and passage bibtex.
- BibTeX files: a group author in braces, such as {World Health Organization}, is read as one name, and "and" inside braces no longer splits names.
- Reminders and Calendar: reading due dates and draft deadlines in a Reminders list (a new list called Passage by default), alerting at 9:00 with a link back to Passage, and draft deadlines as all-day events in a chosen calendar. Ticking a reading reminder off marks the paper as read, and the other way round. Passage changes only items it made, and an item deleted by hand comes back only when its date or title changes. With Reminders on, Passage sends no notification of its own. Remove Everything Passage Added switches both off and deletes what Passage made, ticked-off reminders and an empty Passage list included.
- Find Online: missing reference details (initials, journal, volume, issue, pages, DOI) looked up at Crossref on request, shown for approval and kept next to the index. They fill empty fields only, in the app, the MCP server and the check and render commands; Zotero and .bib files are never changed. Off until the student agrees; only the DOI, or title, first author and year, is sent.
- Literature notes for Obsidian: one Markdown note per paper with the reference, links to the page in Passage and Zotero, reading status, matrix row and highlights. Existing notes are kept up to date; the student's own properties and text are never changed, and a file Passage did not write is never overwritten.
- Builds: the app no longer carries the folder paths of the Mac it was built on, and the highlights in the sample library show "Passage sample library" as their author instead of the name of whoever built the app. A sample library already in use is refreshed at the next launch.

## 0.2.0

- Ask Your Library: answers from your own passages, with numbered sources, through Claude Code, Codex, or an Anthropic or OpenAI API key. Off by default.
- Drafts: Markdown editor with citations from your library, live preview, APA 7 PDF and Word export.
- Full APA 7 reference entries from Zotero and BibTeX, with 2020a and 2020b for same author, same year.
- Check before handing in: unknown keys, incomplete references, quotes compared word for word with the PDF, page numbers.
- Reading List with due dates and reminders; Literature Matrix (sample, method, findings) with optional AI fill and CSV export.
- Word goal and deadline in each draft.
- Settings at the bottom of the sidebar; updates checked, installed and relaunched from the app.
- Dashboard: drafts with progress and deadlines, reading plan, which papers your drafts rely on, matrix coverage, recent highlights and copies.
- Drafts: Undo and Redo buttons for both editors, Save (Command-S) and Revert to Last Save.
- Sample library grown to ten papers, four notes, two drafts (one with three planted mistakes for Check), a reading plan and matrix rows, with seven things to try on the Dashboard. Removing it removes all of it.
- Drafts have two editors: Text (Markdown with an Insert menu for paper details, headings, lists, quotes and citations) and Visual (paper details as a form, blocks you can drag into place).
- Settings open as tiles, each showing what is set now; every page uses cards for its choices (Command-[ goes back).

## 0.1.0

- Search by meaning in PDFs, scans, highlights and Word notes; copy with an APA 7 citation; quick panel on Control-Option-Space.
