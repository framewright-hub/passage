# Handoff spec: Passage for iPad, alpha (M3)

Source designs: three iPad artboards on the Passage mobile canvas (Search, Split View next to a writing app,
Draft with citations), drawn at 1194 × 834 pt (iPad Pro 11 in landscape). Drafts are not part of the alpha;
their spec is at the end for M5.

The alpha does one job end to end: a student points Passage at a folder of PDFs, it reads them on the iPad,
and a description in their own words finds the passage, shows it on the page and copies it with an APA 7
citation. No account, nothing uploaded.

## Layout

`NavigationSplitView` with three columns. Width classes, not device models, decide the layout:

| Window | Columns | Why |
|---|---|---|
| Regular width, 1000 pt or more (full screen landscape, 13 in portrait) | Sidebar 252, results 372, detail fills | The Mac layout, which the student already knows |
| Regular width under 1000 pt (portrait 11 in and smaller, Stage Manager) | Sidebar folds behind its button; results and detail. Today takes the whole width. Choosing a section in the opened sidebar folds it again (`RootView.fit`) | Results and page matter more than navigation |
| Compact width (Slide Over, Split View at 1/3 or 1/2) | One column: search field, results; a result pushes the passage view | This is the replacement for the Mac's quick search panel and must work at 320 to 400 pt |

The detail column is a vertical stack: header (title, page), selected passage card, PDF page filling the rest.

## Design tokens

From `spec/tokens.json`. Names below are the Swift names in `Theme.swift`.

| Token | Value | Use |
|---|---|---|
| `Theme.indigo` | #515B8F | Primary button, selected sidebar row, search field ring, quote rule |
| `Theme.ink` | #292B49 | Text on light surfaces |
| `Theme.paper` | #FAF7EF | Sidebar background base (with `sidebarTint`) |
| `Theme.sidebar` | #F3EFE4 light, system grouped background dark | Sidebar |
| `Theme.selection` | #E4E7F3 light, indigo at 35% dark | Selected result, filter chip on |
| `Theme.highlight` | #F7E08A | Passage marked on the PDF page |
| `Theme.secondaryText` | #5F5A4C light, secondary label dark | Counts, captions, byline (passes 4.5:1 on both sidebar and white) |
| `Theme.quoteFont` | Source Serif 4 Regular if bundled, else New York (`.serif` design) | Quote in the passage card, 19 pt, line spacing 1.5 |
| Interface | SF Pro (system) | Everything else. Sizes are written as points (`look.ui`, `Theme.serif`) but all follow one scale: the app's own text size times the system Dynamic Type factor (see Accessibility) |
| Spacing | 4, 8, 12, 16, 20 pt | Column padding 16 (results) and 20 (detail); card padding 18 × 20 |
| Radius | 10 buttons and rows, 12 search field, 14 cards | |
| Touch target | 44 × 44 pt minimum | Every button, chip and row |

Dark mode: the sidebar and cards take the system grouped backgrounds; indigo and the highlight stay; the PDF page
keeps white paper unless a reading surface other than Automatic is chosen (phase 2).

### Study Desk, the default look (from 7 December 2026)

The default look (Settings, Appearance, Passage Default) is the Study Desk from the Morrow prototype, with colours
taken from the desktop icon. Tokens are `Desk` in `Theme.swift` and `studyDesk` in `spec/tokens.json`; every
token has a light and a dark value. The premium styles (Midnight Scholar, Sage Study, Burgundy Library, Ocean Ink)
keep their own colours through `MobileAppearance`.

| Part | Rule |
|---|---|
| Canvas | Indigo grey (`canvas`), the content column and the detail column |
| Sidebar | Paper (`sidebar`) running to the bottom of the screen: brand mark and "Passage" in serif, groups Library, Plan and Work, Settings and the index status at the foot. Chosen row: `selection` fill, `accentText` label |
| Cards and rows | Paper (`card`) with 24 pt corners and no border; list rows are 16 pt cards with no separators; the chosen row takes `selection` |
| Dark card | One per screen: Continue on Today, the chosen result and the evidence card in Search. Text `onDark`, quote rule and primary button in `lamp` |
| Buttons | 48 pt minimum height, 14 pt corners, 15 pt semibold. Primary: indigo with white text; on a dark card: lamp with ink text; secondary: paper |
| Type | Serif (New York) for screen titles, card headers, document titles, quotes and big figures; SF Pro for the rest |
| Today | Date and greeting, sample library notice, then cards: Continue, Due soon, Reading ring, Literature matrix, Library figures, Recent copied. Three columns from 900 pt, two from 560 pt, one below |
| Status colours | Overdue `danger`, done `ok`, both with a lighter dark-mode value so they pass on the dark canvas |

## Components

| Component | Content | Behaviour |
|---|---|---|
| Sidebar row | SF Symbol, label, count (tabular figures) | Selected: `selection` fill and `accentText` label (Study Desk). Sections: Today, Search; Library (All Documents, Papers, Notes, Highlights); Plan (Reading List, Literature Matrix); Work (Drafts, Ask Your Library, Copied); Settings at the foot |
| Index status | "14 documents · 119 passages", "Index on this iPad, up to date" or "Reading 9 of 14…" with a progress bar | Bottom of the sidebar; tap opens Settings, Library |
| Search field | Placeholder "Describe the passage in your own words" | Searches 300 ms after typing stops and on Return; the clear button empties results. Focused on launch and by ⌘F |
| Filter chips | All, Papers, Highlights, Notes, count of results on the right | Single choice; chip on uses `selection` fill and indigo border |
| Result row | Title (one line, tail truncated), passage (up to 4 lines), citation chip and kind | Tap selects and shows it in the detail column; the selected row has the `selection` fill and 12 pt radius. Context menu: Copy Quote and Citation, Copy Citation, Copy Narrative, Open Page |
| Passage card | "SELECTED PASSAGE" caption, the quote with an indigo rule, byline in bold, journal line | Text selectable |
| Action buttons | Copy Quote and Citation (primary), Citation, Narrative, Share (icon) | Copy shows a toast "Quote and citation copied" for 2 s and records it in Copied. Share opens the share sheet with the quote and citation as text |
| Drag | The passage card | Drag provides the same text as Copy Quote and Citation, so dropping into Pages, Word or Notes inserts quote and citation |
| PDF page | PDFKit `PDFView`, single page continuous, auto scales to width | Opens on the passage's page; the passage's text is marked with `highlight`, the view scrolls to it |
| Find Online | Under an incomplete reference in a paper's detail: what is missing (`References.gaps`) and Find Online… on a `card2` card | Asks first (Look Up, Look Up and Don't Ask Again, Cancel) unless allowed in Settings, Library. Sends the DOI, or title, first author and year, to Crossref. A sheet shows each field as Now and After; Add These Details keeps them in `completed-references.json` (the Mac's file and rules), the .bib is never changed. Settings, Library shows how many papers have kept details and removes them after a confirmation |

## States

| Where | State | Shows |
|---|---|---|
| First launch | No library | Setup: "Where are your papers?" with Folder of PDFs (required), BibTeX file and Notes folder (optional), and "Look around with the sample library" |
| Setup | Reading | Progress "Reading your papers 9 of 14"; "You can start searching now; new passages appear as they are ready." Search is enabled from the first indexed paper |
| Setup | A file in iCloud not downloaded | Indexed once downloaded; the status line says "Waiting for 3 files from iCloud" |
| Search | Empty query | Last five searches, then "Try: are confident witnesses usually right" when the sample library is in use |
| Search | No results | "Nothing found for this. Try other words, or check that the paper is in your folder." |
| Search | Index unavailable | "The library could not be opened" with Rebuild Index; the reason goes to the log, not the screen |
| Detail | Nothing selected | "Choose a passage to see it on its page." |
| Detail | PDF missing or moved | The card stays; the page area says "This PDF is no longer in your folder" with Update Library |
| Notes | A note selected | No PDF; the card shows the note text and the copy actions copy the note as it is ("Note text copied") |
| Copy | Done | Toast at the bottom of the detail column, announced to VoiceOver |

## Edge cases

- Long titles: one line in results, two lines in the detail header, full title in VoiceOver.
- Passages are 40 to 90 words; the results list cuts at 4 lines, the card shows all of it.
- A query is cut at 500 characters (same as `passage://search`).
- Large libraries: the results list is lazy; search runs off the main thread and only the latest query's results are shown.
- Folder access lost (bookmark stale or the folder renamed): Settings shows the folder in orange with Choose Again.
- Word notes (.docx) are skipped in the alpha with a line in the status: "Word notes are not read on iPad yet". (A reader of Passage's own is a separate task.)

## Keyboard and accessibility

| Keys | Action |
|---|---|
| ⌘F | Focus the search field |
| ↑ ↓ | Move through results |
| Return | Copy quote and citation of the selected result |
| ⌘Return | Copy citation only |
| ⌥Return | Copy narrative citation |
| ⌘O | Open the PDF page full screen |

- Focus order: sidebar, search field, chips, results, passage card, action buttons, PDF page.
- VoiceOver reads a result as "Ortega et al., 2023, page 1. The relation weakened sharply…"; the citation chip is part of that label, not a separate stop.
- Icon-only buttons have labels (Share passage, Settings). The highlight on the PDF page is not the only signal: the card names the page.
- Text follows Dynamic Type up to Accessibility 2 (about 1.9 times the default) and stops there, so three columns still read; the app's own text size in Settings multiplies it. RootView turns the system size into `look.system` and `Theme.type`. Today drops to two cards across, then one, as the text grows (it counts its width in text units), the reading ring grows with its label, and the sidebar scrolls to the rows below. Checked in the simulator at XXXL and Accessibility 2 (7.12.2026); not checked with VoiceOver.
- Secondary text uses the `muted` token (`.muted()`), never the system `.secondary`: that see-through grey falls to about 3.3:1 on the paper cards in light mode. Buttons (`DeskButtonStyle`, `OnDarkButtonStyle`) follow Dynamic Type like the serif titles. Small links ("All") keep a 44 × 44 pt target.
- Checks: `scripts/check-tokens.sh` computes the contrast of every Study Desk text colour on every surface (4.5:1 or more, light and dark); the UI test `Apps/iPad/UITests/AccessibilityAudit.swift` runs the system accessibility audit on every section (`xcodebuild test`). The audit's own contrast and "text clipped" checks are left out there, as they flagged text the tokens give 9:1 to 15:1.

## Motion

| Element | Trigger | Animation | Duration |
|---|---|---|---|
| Results | New results | Cross-fade, no slide | 150 ms ease-out |
| PDF page | New selection | Scroll to the passage | System |
| Toast | Copy | Fade and rise 8 pt | 200 ms in, 2 s hold, 200 ms out |

All motion is replaced by a plain fade, or nothing, with Reduce Motion on.

## Split View and Slide Over (the quick search replacement)

In a compact window Passage shows only the search field, the results and, after a tap, the passage card with
the copy buttons and a small page preview. The card carries the caption "Drag into your paper". The point of this
layout is to sit next to Pages, Word or Google Docs: search, then drag or copy, without switching apps.

Rules for narrow windows (checked at about 420 pt, 7 December 2026):

- Choosing a section from the sidebar opens its list (`compactColumn = .content`); Today has no list column, so it
  opens its detail (`.detail`).
- On iPadOS 26 the window controls sit over the top of the sidebar. `WindowControlsProbe` measures them and the
  brand header moves right by that width.
- Rows of buttons use `ViewThatFits`: one row when it fits, otherwise named buttons in one row and icon buttons
  in a second. Status lines and hints wrap (`fixedSize(horizontal: false, vertical: true)`) instead of truncating.
- Lists that hold cards (Copied, Settings categories) use `insetGrouped`, so cards keep a margin from the window edge.

## Drafts (M5, not in the alpha)

Three panes: draft list 236, editor, Check panel 326. Citations render as chips in the editor (`selection` fill),
a citation not in the library as an orange chip ("not in library"). The Check panel lists findings with a shape and a
label per level (square for unknown source, circle for a quote that differs, plain for an incomplete reference) so
colour is never the only signal; tapping one moves the cursor to it. The formatting bar above the keyboard has
Cite, Quote, Heading and List. Drafts are Markdown files in a folder the student chooses (iCloud Drive by default).
The Export menu offers an APA formatted PDF and Word (.docx). The Word file comes from `WordWriter` in PassageCore
(the iPad has no system Word writer): Times New Roman 12, double spacing, title page, page number top right,
headings, block quotes and a reference list with a hanging indent, opened by Word in its current mode.
