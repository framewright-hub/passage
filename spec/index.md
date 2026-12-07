# Search index

Source of truth: `Sources/PassageCore/Store.swift`, `Extract.swift`, `Embed.swift`, `Bert.swift`, `Search.swift`.
Each device builds its own index from the student's files; indexes are not copied between devices.

## SQLite schema

```sql
CREATE TABLE docs(id INTEGER PRIMARY KEY, source TEXT, path TEXT UNIQUE, zkey TEXT,
                  title TEXT, authors TEXT, year TEXT, citekey TEXT, mtime REAL);
CREATE TABLE chunks(id INTEGER PRIMARY KEY, doc_id INTEGER REFERENCES docs(id) ON DELETE CASCADE,
                    kind TEXT, page_label TEXT, page_index INTEGER, text TEXT, comment TEXT);
CREATE TABLE vecs(chunk_id INTEGER REFERENCES chunks(id) ON DELETE CASCADE, vec BLOB);
CREATE INDEX vecs_chunk ON vecs(chunk_id);
CREATE INDEX chunks_doc ON chunks(doc_id);
CREATE VIRTUAL TABLE chunks_fts USING fts5(text, tokenize='porter unicode61');
CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT);
```

The SQLite build must include FTS5 with the porter tokenizer. On Android, bundle SQLite with the app instead of
relying on the system copy.

`chunks.kind` is one of `text` (a passage of a PDF), `highlight` and `comment` (annotations in a PDF), `md`
(a passage of a note). `page_label` is the page number printed on the page when the PDF has one, else the
page index plus one; it is what citations use.

## Paths

`docs.path` is the full path as the file system lists it (on Apple systems a folder under /var is listed as
/private/var). On iPadOS and Android an app's own folders can move when the app is updated or reinstalled, and a folder
the student chose can come back at a new path. The app keeps the folder each source was read from in `meta`
(`root.pdfs`, `root.notes`, in the same canonical form) and, when it has moved, rewrites the beginning of the paths under
it before the next update (`Store.relocateFolder`), so the files count as unchanged and keep their passages and vectors.

## Order of indexing

Files are indexed in order of their full path (plain string comparison): the PDF folder first, then Zotero
attachments (macOS only), then notes. Chunk ids
therefore follow that order in a new index, and ranking uses them to break ties (below).

## Passages

1. Text of a page, with line-end hyphenation joined and white space collapsed.
2. Split into sentences (Apple: `NLTokenizer(unit: .sentence)`). Sentences under 4 words are dropped.
3. Sentences are grouped into passages of about 40 to 90 words, with one sentence of overlap.
4. Text after a heading that starts the reference list is not indexed.

Notes (Word, OpenDocument, RTF, Markdown, plain text) give one line per paragraph; paragraphs are grouped into
passages of about 40 to 110 words and long ones split by sentences. Word (.docx) and OpenDocument (.odt) text is the
body's paragraphs in order, without footnotes, comments, headers, deleted tracked changes or field codes: on macOS
the system's text reader gives it, elsewhere `WordReader` (ZIP and XML), and the two agree.

Sentence splitting is the step most likely to differ on Android (`BreakIterator`). The golden tests show it:
a different split moves passage boundaries and changes which passage comes first.

## Vectors

- Model: BAAI/bge-small-en-v1.5, 384 dimensions, WordPiece tokenizer (lowercase, accents stripped), input cut
  at 256 tokens.
- One vector per passage: the passage text, followed by a space and its comment when it has one. The vector is the
  output for the `[CLS]` token, L2-normalised, stored as little-endian float32 in `vecs.vec`. (The older `apple`
  model stored one row per sentence; the table allows several rows per chunk for that reason.)
- Queries get the prefix `Represent this sentence for searching relevant passages: `.
- `meta` key `model` names the model; an index built with another model is rebuilt, not mixed.

An Android port passes when its vectors for the sample library have a cosine similarity of at least 0.999 with
the macOS vectors, passage for passage, and its tokenizer produces the same token ids.

## Ranking

- **Meaning:** the score of a passage is the dot product of the query vector with its vector (with several rows
  per chunk, the best one).
- **Words:** FTS5 BM25 over the stemmed words of the query joined with OR (stop words and one-letter words dropped).
- **Hybrid** (the default): reciprocal rank fusion of the top 100 of each list, `1 / (60 + rank)` summed.
- **Ties:** equal scores are ordered by chunk id, lower first. Without this rule the order of equal results
  depended on hash seeding and changed from one run to the next (fixed after 0.4.3).
