import Foundation

/// Integrations on the iPad: references from BibTeX files, literature notes for Obsidian, passage:// links and
/// the quick search behind the Shortcuts actions. The formats are PassageCore's, the same as on the Mac.
extension MobileLibrary {
    // MARK: References

    /// The chosen BibTeX file and any .bib file in the PDF folder, as on the Mac (References.load).
    var bibURLs: [URL] { (folders[.bib].map { [$0] } ?? []) + References.bibFiles(in: folders[.pdfs]) }

    /// Full references by citation key; works without a .bib file know only name, year and title.
    /// Details the student kept from Find Online fill empty fields, as on the Mac.
    func references() -> [String: RefMeta] {
        Crossref.apply(References.load(zotero: nil, bibFiles: bibURLs, docs: docs), supportDir: supportDir)
    }

    /// The hand-in check of a draft (Checker, as on the Mac): quotes are compared with the passages in the index.
    func checkDraft(_ text: String, refs: [String: RefMeta]) async -> [CheckItem] {
        let docs = self.docs
        let found = await withStore { store in
            Checker.run(text: text, refs: refs) { key in
                docs.first { $0.citekey == key && !$0.isNote }.flatMap { try? store.passages(docID: $0.id) }
            }
        }
        return found ?? Checker.run(text: text, refs: refs) { _ in nil }
    }

    /// The APA 7 reference list entry of a paper as runs of (text, italic), when its details are known.
    func referenceEntry(_ doc: DocRow) -> [(String, Bool)]? {
        guard let r = references()[doc.citekey], r.source != "index" else { return nil }
        return References.entry(r)
    }

    // MARK: Literature notes

    enum NoteOutcome { case created(String), updated(String), unchanged(String), notPassage(String), failed(String), noVault }

    /// Writes or updates the literature note of one paper in the chosen folder. A note found anywhere in the
    /// folder with the same citation key is updated in place; a note Passage did not write is left alone.
    func writeLiteratureNote(_ doc: DocRow) async -> NoteOutcome {
        guard let root = vault else { return .noVault }
        let refs = references()
        let annotations = await withStore { try $0.annotations() } ?? []
        let input = Self.noteInput(doc, refs: refs, annotations: annotations, entry: study.entry(doc.citekey))
        return await Task.detached { Self.save(input, root: root) }.value
    }

    /// Updates every note Passage already wrote in the folder; papers without a note get none.
    func updateLiteratureNotes() async -> String {
        guard let root = vault else { return "Choose a folder for literature notes first." }
        let refs = references()
        let annotations = await withStore { try $0.annotations() } ?? []
        let docs = docs.filter { !$0.isNote }
        let entries = study.entries
        return await Task.detached {
            let existing = Self.notes(in: root)
            var updated = 0, unchanged = 0
            for d in docs where existing[d.citekey] != nil {
                switch Self.save(Self.noteInput(d, refs: refs, annotations: annotations, entry: entries[d.citekey] ?? StudyEntry()), root: root) {
                case .updated: updated += 1
                default: unchanged += 1
                }
            }
            return updated == 0 ? "All \(unchanged) notes are up to date." : "\(updated) notes updated, \(unchanged) already up to date."
        }.value
    }

    nonisolated static func noteInput(_ doc: DocRow, refs: [String: RefMeta], annotations: [Hit], entry: StudyEntry = StudyEntry()) -> LiteratureNote.Input {
        let full = refs[doc.citekey].flatMap { $0.source == "index" ? nil : $0 }
        let highlights = annotations.filter { $0.path == doc.path }.map {
            LiteratureNote.Highlight(kind: $0.kind, text: $0.text, comment: $0.comment, pageLabel: $0.pageLabel, pageIndex: $0.pageIndex)
        }
        return LiteratureNote.Input(
            citekey: doc.citekey, title: full?.title ?? doc.title,
            authors: full.map { $0.authors.map(References.person) } ?? doc.authors,
            year: full?.year ?? doc.year, doi: full?.doi,
            journal: full?.type == "article" ? full?.container : nil,
            reference: full.map { References.entry($0) },
            zoteroKey: nil, status: entry.status, due: entry.due,
            sample: entry.sample, method: entry.method, findings: entry.findings,
            highlights: highlights)
    }

    nonisolated static func save(_ input: LiteratureNote.Input, root: URL) -> NoteOutcome {
        let url = notes(in: root)[input.citekey] ?? root.appendingPathComponent(LiteratureNote.fileName(input.citekey))
        let name = url.lastPathComponent
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            guard let old = try? String(contentsOf: url, encoding: .utf8) else { return .failed("Cannot read \(name).") }
            guard let new = LiteratureNote.update(old, with: input) else { return .notPassage(name) }
            if new == old { return .unchanged(name) }
            do { try new.write(to: url, atomically: true, encoding: .utf8); return .updated(name) }
            catch { return .failed("Cannot write \(name).") }
        }
        do {
            try LiteratureNote.create(input).write(to: url, atomically: true, encoding: .utf8)
            return .created(name)
        } catch { return .failed("Cannot write \(name).") }
    }

    /// Notes Passage wrote, by citation key, wherever they are in the folder (notes get moved around a vault).
    nonisolated static func notes(in root: URL) -> [String: URL] {
        var out: [String: URL] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return out }
        for case let u as URL in e where u.pathExtension.lowercased() == "md" {
            guard let s = try? String(contentsOf: u, encoding: .utf8), let key = LiteratureNote.citekey(ofNote: s) else { continue }
            if out[key] == nil { out[key] = u }
        }
        return out
    }

    static func message(_ o: NoteOutcome) -> String {
        switch o {
        case .created(let n): return "Literature note written: \(n)"
        case .updated(let n): return "Literature note updated: \(n)"
        case .unchanged(let n): return "\(n) is up to date"
        case .notPassage(let n): return "\(n) was not written by Passage, so it was left as it is"
        case .failed(let m): return m
        case .noVault: return "Choose a folder for literature notes in Settings, Library."
        }
    }

    // MARK: Links

    /// The page index of the page printed as `label` in a document (passage://open?key=…&page=5).
    func pageIndex(docID: Int64, label: String) async -> Int? {
        await withStore { store -> Int? in
            let s = try store.db.prepare("SELECT page_index FROM chunks WHERE doc_id=? AND page_label=? AND page_index IS NOT NULL LIMIT 1")
            s.bind(1, docID); s.bind(2, label)
            return s.step() ? Int(s.int(0)) : nil
        } ?? nil
    }

    static func link(_ h: Hit) -> String? {
        isNote(h) ? nil : PassageLink.open(key: h.citekey, page: h.pageLabel).absoluteString
    }

    // MARK: Shortcuts

    /// The best passage for a description, read from the index on this iPad without the app's window
    /// (the Quote from Passage action in Shortcuts). nil when there is no index yet or nothing matches.
    nonisolated static func quickSearch(_ query: String, supportDir: URL? = nil) -> Hit? {
        let base = supportDir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Passage")
        let path = base.appendingPathComponent("index.sqlite").path
        let q = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !q.isEmpty, FileManager.default.fileExists(atPath: path), let model = modelDir,
              let store = try? Store(path: path), let embedder = try? Embedder(model: model.path) else { return nil }
        return (try? Searcher(store: store, embedder: embedder).search(q, mode: "hybrid", limit: 1))?.first
    }
}
