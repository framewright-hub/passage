# Changelog

## 0.14.0

- Open a chapter map in Settings → Index → Review a PDF. Search nested bookmarks and select a chapter to jump to its page.
- Navigate PDFs without bookmarks using automatically grouped page ranges. The source document stays unchanged.

## 0.13.0

- Review scanned PDFs one page at a time in Settings → Index. Compare embedded text with Apple Vision and optional OCRia. Save corrections locally without modifying the source PDF.
- Search corrected pages and extracted tables. Passage refreshes entries when the reader, table settings or corrections change.
- Vision works out of the box. OCRia requires a separately installed local LiteParse 2.26.0 runtime and model. This download does not include them.

## 0.12.0

The Reading Room: a new main window on the Mac.

- The sidebar is gone. A bar at the top holds Search and Dashboard, and four menus for the rest: Library (All Documents, Papers, Notes), Your Work (Highlights, Copied), Plan (Reading List, Literature Matrix, Map of Works, Synthesis) and Write (Drafts, Ask Your Library). Settings is the gear on the right. A new Go menu in the menu bar lists the same sections; Command-1 opens Search and Command-2 the Dashboard.
- Search reads like a desk: the paper on the left, open at the page with the passage marked and the lines before it in view, and on the right the selected passage in full with its source, Copy Quote and Citation, Add to Draft and More, and the results under it. The divider between the two can be dragged, and its place is remembered. Arrow Up and Down in the search field step through the results, as do Command-Up and Command-Down.
- Highlights use the same layout: the paper on the left, the highlight with its comment and the list on the right.
- The Dashboard starts with what you are reading and what you are writing: the most urgent paper of the reading list with the plan as a bar, the two drafts with the nearest deadline, and your latest highlight. The counts, sources, matrix and recent copies follow below. With the sample library, the seven things to try are folded under Show.
- Paper tone and serif titles in the Passage style, in light and dark. It is now the default: if you never picked a style, Passage switches to it with this update. A style you picked stays, and macOS and the other styles are still in Settings > Appearance.
- The index status, Update Library and Setup moved from the sidebar to Settings; Update Library is also on the Dashboard, and the bar shows progress while Passage reads your files.
- Fixed: after stepping to another result with the keyboard, Shift-Command-C and Option-Command-C could copy the passage that was selected before. They now always copy the passage on screen.
- Fixed: at the smallest window size the buttons under the selected passage no longer run off the edge; they wrap to two rows.
- Not changed: the quick search panel, the menu bar icon, the iPad app, your index, drafts and settings.

## 0.11.1

- Synthesis now opens: click a number to see the highlights counted in it, a work name for everything from that work, a theme heading (or a theme in the new left list) for that theme across all works. Each highlight shows its comment, summary and tags, with Open highlight and Open PDF. Chapters come first, then tags; filter, sort, totals, and export to CSV or Markdown with the quotes.

## 0.11.0

A deeper sample library, and Reset Data.

- The sample is now a made-up doctoral project in forensic psychology (Mara Kessler at Northfield University, both fictional): 26 papers with 68 highlights and comments, seminar, supervision, methods, conference and committee notes, three thesis drafts (eyewitness identification, interrogation and confessions, a method section), a reading plan and a synthesis table. Every page and note says it is fictional demo data.
- The highlights are filed under five thesis chapters and carry summaries and topic tags, so Synthesis and the Map of Works have something to show from the first minute. Removing the sample removes all of it.
- Settings > Sources: Reset Data. It disconnects your PDF, Zotero, notes and bibliography sources, moves your drafts to the Trash, and clears the index, Study entries, chapters, summaries, assistant history and the sample, so you start from zero. Your own files are not deleted. Your settings stay. Two confirmations are needed, and the second one defaults to Keep My Data.

## 0.10.0

Tables in your PDFs become passages you can search and quote.

- Read tables from the page images (Settings > Index, off until you turn it on): pages whose text looks like a table (several numbers on many lines, or "Table 3") are drawn and read with Apple Vision on this Mac. Each table is added as a passage in Markdown, with one sentence per row so that a search such as "BART results on factual details" finds the row. The text of the page is not replaced.
- Tables show with a table icon and the note "Table read from the page image. Check it against the PDF before you quote it." Reading is geometry, not understanding: simple tables come out well, tables with several header levels or row labels over two lines can have values in the wrong column, and a number can be misread. The result is shown as printed so you can see it.
- It applies to papers read from now on. To include papers already in your library, use Rebuild Index. Expect a slower index: about half a minute more per paper with several table pages.
- Not done: charts. Vision reads the words around a chart (axis names, legend), not the values of its bars or lines, so charts are not added. Searching for "the highest score" does not compare numbers: the search finds the table, you read the answer in it.
- `passage tables paper.pdf [page]` prints the tables Passage reads from a PDF, and `passage index --tables` reads them while indexing.
- New checks in `passage insight-selftest` (27 checks now).

## 0.9.1

- Voice search (Settings > Quick Search, off until you turn it on): a microphone button in Search lets you say what you remember. macOS asks for the microphone and for speech recognition the first time you press it. Passage listens only while the button is on, keeps no recording, and uses on-device recognition only: if your language has no on-device model it refuses instead of sending audio to Apple's servers (add the language under System Settings > Keyboard > Dictation). The app now carries the microphone entitlement, which only takes effect once you allow it.

## 0.9.0

Reading across your library: summaries on this Mac, a map of your papers, a synthesis table.

- Summarize and tag on this Mac (Highlights, right-click): Apple Intelligence reads one highlight and writes a one-sentence summary, the claim, the method and the results when the passage states them, and a few topic tags. It runs only on the device model, whichever AI provider you chose for questions, so nothing is sent anywhere. It needs a Mac with Apple Intelligence turned on; otherwise the item stays grey and says why. Readings are kept in digests.json next to the index. A reading is a summary of the passage, not of the paper: check it against the text.
- Map of Works (Plan): each work is a point placed by what it is about, computed from the meaning vectors Passage already has. Works that are about the same things are linked. Click one to see its neighbours, double-click to open it.
- Compare side by side (Map of Works): for a work and one of its neighbours, the passages that say nearly the same, set next to each other with their citations.
- Synthesis (Plan): works against themes. Themes are your thesis chapters and the topic tags from the on-device reading; a cell counts the highlights of that work on that theme. Export CSV opens in Numbers or Excel.
- Translate on this Mac (Highlights, right-click): the system translation, with the language downloaded once and the text kept on the device (macOS 14.4 and later).
- New checks: `passage insight-selftest` (17 checks) and `passage map --db index.sqlite` to see the groups in a terminal.
- Not in this version: highlight colours as a synthesis column (colours are not stored in the index yet), reading tables and charts with Vision, voice search (it would need microphone and speech permissions, which Passage does not ask for today), and "smart citations" (whether later papers support or contradict a work, which needs a paid service such as Scite).

## 0.8.0

Writing without losing the source: Passage reads your draft against your library.

- Sources (Writer toolbar): reads every sentence of a draft and shows which cited works are close to the sentence that cites them, which are loose or far, which sentences have no source but passages in your library on the same subject, and which sound like claims and match nothing. Add Citation puts `[@key, p. 5]` before the full stop. A match means the subject fits, not that the source proves the claim: read the passage first. Matching happens on this Mac.
- Find Passage in Passage (any app: select a sentence, then the app menu > Services): opens Quick Search with the selected text as the question. If macOS hides it, turn it on in System Settings > Keyboard > Keyboard Shortcuts > Services > Text.
- Compare Views (search header): among the results for one question, pairs of passages from different works that point in opposite directions (more against less, effect against no effect). It compares wording, not findings, so it is a place to read both sources, never a verdict.
- Chapters (Highlights): name the chapters of your thesis, file highlights under them (right-click a highlight), filter by chapter, and copy a chapter's highlights as quotations with citations for a draft. Chapters are kept in chapters.json next to the index.
- Worth another look (Dashboard): three highlights you have not seen for a while, the same all day and different tomorrow.
- Court opinions: a paper whose title is a case (for example Daubert v. Merrell Dow Pharmaceuticals, Inc., 509 U.S. 579 (1993)) is cited as a case: (Name, 1993, p. 590) or Name (1993). The page is the reporter page, taken from star pages (*590) in the text when the PDF has them. Check legal citations against your style guide; reference list entries for cases are not made yet.
- New checks: `passage sources-selftest` (36 checks) and `passage claims draft.md` to see the findings in a terminal.

## 0.7.0

Comfort for daily writing: a shortcut you choose, Passage in Spotlight, narrower searches, folders left out, context.

- Quick Search shortcut: choose Control-Option-Space (as before), Option-Space, Shift-Command-Space, Control-Space or Command-Space in Settings > Quick Search. Passage tells you when macOS already uses the keys. Command-Space works once you turn off the Spotlight shortcut in System Settings; Passage never changes a macOS shortcut itself.
- Passages in Spotlight (off until you turn it on): titles, authors and your highlights show up when you type in Spotlight, and a click opens the paper at its page. Spotlight matches the words you type; Quick Search still matches the meaning. Turning it off removes everything again.
- Year filter next to All, Papers, Highlights and Notes: show only passages from works published in a range, for example the last five years. Works with no date are left out of a range; your notes are not.
- Folders Passage must not read (Settings > Library): interviews, case files or anything under an ethics approval (IRB). Passage skips them and removes what it already read from them at the next update.
- In context: below the selected passage, the passage before and after it and your highlights on the same page, so a quote can be checked before it is pasted.
- Menu bar: "Reading for today" lists readings from your plan that are due today or late; a click opens the paper.
- New check: `passage comfort-selftest` (28 checks).
- Not in this version: a desktop widget. Widgets need an app extension, which this project's build (without Xcode) cannot make.

## 0.6.0

A security and privacy update after a full audit of the Mac app.

- Privacy Center in Settings > Privacy: every feature that can send something off this Mac in one place, each with how it works, what it sends, to whom and what you get by turning it on. Each one can be turned off, the consent date is shown, and Stop All Sending turns everything off at once. A list shows what was sent in the last 30 days, and a second one what Passage keeps on this Mac, with buttons to delete it.
- Setup has a new Privacy step. Nothing is switched on for you: checking for updates is now off until you turn it on (before 0.6.0 it was on by default).
- Updates: an update must carry a valid Ed25519 signature from Framewright before it is installed, in addition to the checksum and the code signature. The app is signed with the Hardened Runtime.
- AI helper: Ollama models marked cloud count as sending, not as "on this Mac", and are never picked automatically. Codex runs with its tools, web search and your own Codex settings turned off. Setup offers three plain choices: no AI, on this Mac, or a company.
- AI features that need a helper (fill the matrix, organize) explain what is missing and open the AI settings, instead of a greyed-out button.
- Reminders and Calendar show which account (iCloud, Google, Exchange, this Mac) a list or calendar belongs to.
- Claude and ChatGPT connection: Passage notices when the entry points to another copy of the app and offers Update or Remove.
- Search: titles, author lines, headings, page numbers and running heads are no longer indexed as passages, so results are the text itself. The library is reindexed once after the update.
- Check: a citation with a page that the PDF does not have is reported (for example p. 9 of a two-page PDF).
- Result card: Copy Quote and Citation and Add to Draft stay as buttons; the other copy options moved to a More menu.
- Reading List and draft deadlines: dates show as "7 Dec 2026" with a calendar to change them, instead of 7/12/2026, which reads as 12 July in the US.
- Literature Matrix: columns fit the window; right-click a column header to hide one. Hidden columns and widths are remembered, and the CSV export keeps every column.
- Move for Me: when Passage is not in Applications, one button copies it there, opens the new copy and puts the old one in the Trash. A Passage already in Applications is replaced only after asking.
- Crossref: when Crossref is busy, Passage waits and tries again (up to three times) instead of failing at once.
- Anthropic: Claude Haiku is sent without the server-side fallback, which it does not have.
- API keys: saved in the data protection keychain when the build allows it, otherwise in the login keychain as before. Question history moved from the preferences file to a private file (readable only by you).

## 0.5.3

- Dashboard, sample library: after Hide, the "Seven things to try" heading stays with a Show button that brings the steps back. Before, only reinstalling the sample library did.

## 0.5.2

- Passage for iPad, alpha: the source is in [`Apps/iPad`](Apps/iPad/README.md) and builds with Xcode. There is no download yet: an iPad app can only be installed from the App Store, TestFlight or your own Xcode build. With a free Apple ID an Xcode build runs on your iPad for 7 days, then needs building again.
- On the iPad: setup with your own folders or the sample library, search by meaning on the device, the passage marked on its PDF page, copy with the citation, Copied, Reading List with reminders, Literature Matrix, Dashboard, Drafts with Cite, Quote and Check, the AI helper (Apple Intelligence or your own API key), Find Online for incomplete references (Crossref, after asking), passage:// links and Shortcuts actions. The same file formats as the Mac (`spec/`), so a library, plan and drafts can move between the two.
- New on the iPad in this version: Drafts, Export, Word (.docx). The paper comes out in APA 7 layout: title page, double spacing, headings, block quotes, a reference list with a hanging indent and the page number top right. Word opens it in its current mode, not Compatibility Mode.
- Not on the iPad yet: importing a Word paper as a draft, the visual editor, Zotero's database, the MCP server and automatic paste. The iPad app is in English and was tested in the simulator and on one iPad Air (M3).
- The Mac app has no changes in this version.

## 0.5.1

- Search: results with the same score now always come in the same order. Before, their order could change from one search to the next.
- Drafts: Cite and Quote never put a citation inside another one. With the cursor inside `[@key, p. 4]` or `@key`, the new citation goes right after it.
- AI Helper: permission to send passages to your own server (Other, OpenAI compatible) is now kept per server address, so pointing Passage at a different server asks again. If you had allowed your server before, Passage asks once more.
- AI Helper: API keys are saved for this device only (`WhenUnlockedThisDeviceOnly`), so they no longer travel in a backup to another device.
- For developers: the platform-neutral code moved to `Sources/PassageCore`, ready for an iPad app ([ADR 0001](docs/adr/0001-passage-core.md)). `scripts/check-core.sh` checks that it builds on its own; `spec/` describes the formats every Passage app shares, and `scripts/golden.sh` runs the golden tests on the sample library.

## 0.5.0

- Shortcuts, Siri and Spotlight: five actions. Find in Passage, Quote from Passage (quote and citation, citation only or narrative, without opening the window), Cite Paper, Add to Reading List (with a due date) and Open Paper (on a page). Papers can be picked from the library in Shortcuts by title, author or citation key. Siri phrases such as "Quote from Passage" and "Search Passage".
- Apple Intelligence: the literature matrix gets its rows as three typed fields from the on-device model, so a row no longer fails on an answer that is not valid JSON.
- Apple Intelligence: Ask Your Library can search again. When the first passages do not answer the question, the model searches your library in its own words (up to three times, at most four more passages); those passages are numbered after the first ones and listed with the answer.
- Building: with Xcode installed, `build-app.sh` adds the metadata the Shortcuts actions need. A build with Command Line Tools only works as before, without the actions.
- Tests: passage organize-selftest also checks the matrix row parser and the numbering of passages found by the search tool.

## 0.4.4

- Settings, Appearance: the Passage style, drawn from the app icon (the same palette as Passage on iPad). Paper cards on a mist of the icon's indigo, ink text, the highlighter yellow for highlights. Unlike the other styles it has a light and a dark version and follows the Light or dark setting.
- The Passage style uses the palette's ink and muted colours for text instead of the system greys, so every text and background pair passes WCAG AA (4.5:1) in light and dark. Selected rows keep white text.
- PDF pages stay light paper in the Passage style, also in dark mode.
- Done, overdue and error colours, and the window accent in a few places that still used the system colour, now follow the chosen style.

## 0.4.3

- Highlights: fixes the layout of 0.4.2, where the sidebar and the buttons could be pushed out of the window. The PDF preview is now as tall as the window leaves room for and scrolls with the card.

## 0.4.2

- Highlights: the PDF preview fills the height of the window under the highlight card.

## 0.4.1

- Add to Draft: choose which draft the quote or citation goes into. The open draft gets it at the cursor, another draft at its end.
- Copy Citation on a paper is now kept in Copied.

## 0.4.0

- Check before handing in: click a finding to jump to the place in the draft (text editor and visual editor). Clicking again goes to the next place it occurs.
- Drafts: Import. A paper started in Word, RTF, OpenDocument, HTML, Markdown or text becomes a draft that is already formatted: title page fields, APA heading levels, block quotes, lists, page breaks, and (Author, Year) citations linked to works in the library. The reference list is left out because Passage builds it. The original file is not changed. Also by dropping a file on the draft list.
- AI Helper: an "In use now" summary shows the chosen way, model, readiness, what is sent out and whether the key is saved. Choices are saved as they are made.
- Settings, Library: Organize with AI for the PDF folder and the notes folder. The AI helper proposes topic folders; you edit the proposal and confirm before any file moves. Files are only moved (never renamed, overwritten or deleted), the index follows them without reading anything again, and the move can be undone.
- A PDF keeps its citation key from library.json when it sits in a subfolder.
- Tests: passage organize-selftest.

## 0.3.1

A security and reliability release after a full review of the code. Updating is recommended.

Security:

- AI helper, other server: the address must start with https, so the API key and the passages are encrypted on the way. Plain http is accepted only for a server on this Mac (localhost). An address that is not a web address is refused with a message instead of ending the app.
- AI helper through Claude Code or Codex: the program now runs without the tools, MCP servers, hooks and personal instructions from the student's own Claude Code or Codex settings. Text in a PDF can no longer reach those tools through an answer, and personal instructions no longer leak into answers.
- Answers from the AI helper and release notes are shown without links to click. A link written into a PDF and repeated by the AI can no longer open a web page or another app.
- Updates: the download is accepted only from this repository's releases on github.com over https, and the unpacked app must be a real app folder. The checksum and same-signer checks stay as they were.
- LaTeX and BibTeX export: pages, year, DOI, URL and citation keys from Zotero, .bib files and Crossref are written as text and can no longer carry LaTeX commands into main.tex or references.bib.
- Zotero: an attachment path that points outside Zotero's storage folder is skipped.
- Literature notes: text from a paper that looks like Passage's end marker can no longer cut the note in two.
- MCP server: a number far out of range from the client is refused instead of stopping the server.
- The search model's files are checked before use, so a damaged file gives an error instead of reading outside it.
- Claude Desktop and Codex setup: a quote or backslash in the path to Passage is escaped in config.toml.

Fixes:

- Passage no longer quits when Claude Code or Codex stops before reading the question (not signed in, an older version).
- Scanned PDFs are read a few pages at a time. A scanned book of several hundred pages no longer fills the Mac's memory.
- A folder chosen, changed or removed while the library is being updated is no longer ignored: the update runs once more with the new sources. The same holds when a newer sample library replaces an older one at launch.
- The index waits for a moment instead of failing when it is read while it is being updated.
- Remove Sample Library moves only the drafts the sample added to the Trash. A draft of your own with the same name stays.
- LaTeX export no longer stops on pasted text with unusual invisible characters.
- Temporary folders made while checking the Claude Code and Codex sign-in are removed.
- New command for developers: passage security-selftest runs 32 checks of the points above.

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
