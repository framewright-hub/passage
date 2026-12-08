import AppKit
import Combine
import ApplicationServices
import Carbon.HIToolbox

/// One thing copied to the clipboard, kept so a reference list can be built later.
struct CopyRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    var text: String
    var title: String
    var citation: String
    var path: String
    var pageIndex: Int?
    var date: Date
}

/// Shared state of the app: settings, the index, search, copying. Used by the quick panel,
/// the main window and the settings window, so they always agree. Published values change on the main thread.
final class Library: ObservableObject {
    static let shared = Library()

    // settings
    private let defaults = UserDefaults.standard
    @Published var format: String { didSet { defaults.set(format, forKey: "format") } }
    @Published var pdfFolder: String? { didSet { defaults.set(pdfFolder, forKey: "pdfFolder"); if pdfFolder == nil { Access.forget("pdfFolder") } } }
    @Published var zoteroDir: String? { didSet { defaults.set(zoteroDir, forKey: "zoteroDir"); if zoteroDir == nil { Access.forget("zoteroDir") } } }
    @Published var notesFolder: String? { didSet { defaults.set(notesFolder, forKey: "notesFolder"); if notesFolder == nil { Access.forget("notesFolder") } } }
    /// Folders left out of the index (interviews, case files, anything under an ethics approval).
    @Published var excludedFolders: [String] { didSet { defaults.set(excludedFolders, forKey: "excludedFolders") } }
    @Published var autoPaste: Bool { didSet { defaults.set(autoPaste, forKey: "autoPaste") } }
    @Published var bibFile: String? { didSet { defaults.set(bibFile, forKey: "bibFile"); if bibFile == nil { Access.forget("bibFile") }; reloadReferences() } }
    /// Full bibliographic data by citation key (Zotero, BibTeX, then the index).
    @Published var refs: [String: RefMeta] = [:]

    // index state
    @Published var indexing = false
    @Published var progressDone = 0
    @Published var progressTotal = 0
    @Published var lastSummary = "Not indexed yet"
    @Published var lastUpdated: Date?
    @Published var docs: [DocRow] = []
    @Published var annotations: [Hit] = []
    @Published var passageCount = 0
    @Published var problem: String?
    @Published var history: [CopyRecord] = []
    /// Court opinions among the papers by path, and the reporter page of each of their passages (see Legal).
    @Published var legalCases: [String: Legal.Case] = [:]
    var legalPages: [Int64: String] = [:]
    /// true once the index has been read after launch (or could not be): passage:// links wait for it
    @Published var loaded = false

    private var embedder: Embedder?
    private var searcher: Searcher?
    private let searchQueue = DispatchQueue(label: "passage.search", qos: .userInitiated)
    private let indexQueue = DispatchQueue(label: "passage.index", qos: .utility)

    var hasSources: Bool { pdfFolder != nil || zoteroDir != nil || notesFolder != nil }

    var supportDir: URL {
        let d = ProcessInfo.processInfo.environment["PASSAGE_SUPPORT_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }   // used for testing
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Passage")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    var indexPath: String { supportDir.appendingPathComponent("index.sqlite").path }
    var modelDir: URL? {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("model"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("weights.bin").path) { return r }
        let local = URL(fileURLWithPath: "models/bge-small-en-v1.5")
        return FileManager.default.fileExists(atPath: local.appendingPathComponent("weights.bin").path) ? local : nil
    }

    private init() {
        let f = defaults.string(forKey: "format") ?? "apa"
        format = f == "plain" ? "apa" : f
        pdfFolder = defaults.string(forKey: "pdfFolder")
        zoteroDir = defaults.string(forKey: "zoteroDir")
        notesFolder = defaults.string(forKey: "notesFolder")
        excludedFolders = defaults.stringArray(forKey: "excludedFolders") ?? []
        autoPaste = defaults.bool(forKey: "autoPaste")
        bibFile = defaults.string(forKey: "bibFile")
        // bookmarks give access back after a restart (needed in the App Sandbox), and follow moved folders
        if let u = Access.restore("pdfFolder") { pdfFolder = u.path }
        if let u = Access.restore("zoteroDir") { zoteroDir = u.path }
        if let u = Access.restore("notesFolder") { notesFolder = u.path }
        if let u = Access.restore("bibFile") { bibFile = u.path }
        if let d = defaults.data(forKey: "history"), let h = try? JSONDecoder().decode([CopyRecord].self, from: d) { history = h }
        // first run: use the Zotero library if there is one
        if !hasSources && !Access.sandboxed {
            let z = ("~/Zotero" as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: z + "/zotero.sqlite") { zoteroDir = z }
        }
    }

    // MARK: start, reload, index

    func start() {
        guard let modelDir else { problem = "The search model is missing from the app."; loaded = true; return }
        searchQueue.async {
            do {
                let e = try Embedder(model: modelDir.path)
                // an index made by another model is thrown away and rebuilt
                if let s = try? Store(path: self.indexPath), let m = s.meta("model"), m != e.name {
                    for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: self.indexPath + ext) }
                }
                // an index read by an older version of the PDF reader (headings and author lines in quotes) is read again
                else if let s = try? Store(path: self.indexPath), s.meta("model") != nil, s.meta("extract") != Extract.version {
                    for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: self.indexPath + ext) }
                    DispatchQueue.main.async {
                        self.lastSummary = "Reading your library again: quotes now leave out page headings and author lines."
                    }
                }
                self.embedder = e
                self.reloadOnQueue()
                DispatchQueue.main.async { self.startIndexing() }
            } catch {
                DispatchQueue.main.async { self.problem = "Cannot load the search model: \(error)"; self.loaded = true }
            }
        }
    }

    /// Re-reads the index (after indexing). Runs on the search queue.
    private func reloadOnQueue() {
        guard let embedder, let store = try? Store(path: indexPath) else { DispatchQueue.main.async { self.loaded = true }; return }
        searcher = Searcher(store: store, embedder: embedder)
        let docs = (try? store.listDocs()) ?? []
        let ann = (try? store.annotations()) ?? []
        let passages = Int((try? store.counts().chunks) ?? 0)
        let refs = Crossref.apply(References.load(zotero: zoteroDir.map { URL(fileURLWithPath: $0) }, bibFiles: bibURLs, docs: docs), supportDir: supportDir)
        var cases: [String: Legal.Case] = [:], pages: [Int64: String] = [:]
        for d in docs where !d.isNote {
            guard let c = Legal.detect(title: d.title) else { continue }
            cases[d.path] = c
            let ps = ((try? store.passages(docID: d.id)) ?? []).filter { $0.kind == "text" }
            pages.merge(Legal.reporterPages(passages: ps.map { ($0.chunkID, $0.text) }, firstPage: c.firstPage)) { a, _ in a }
        }
        DispatchQueue.main.async {
            self.legalCases = cases; self.legalPages = pages
            self.docs = docs; self.annotations = ann; self.passageCount = passages; self.refs = refs
            self.loaded = true
            Drafts.shared.renderNow()
        }
    }

    /// The page index of a page as cited ("5", "xii") in one document, for passage://open links.
    func pageIndex(docID: Int64, page: String, done: @escaping (Int?) -> Void) {
        let path = indexPath
        searchQueue.async {
            let store = try? Store(path: path)
            let labels = ((try? store?.passages(docID: docID)) ?? []).map { (label: $0.pageLabel, index: $0.pageIndex) }
            let i = PassageLink.pageIndex(for: page, labels: labels)
            DispatchQueue.main.async { done(i) }
        }
    }

    var bibURLs: [URL] {
        (bibFile.map { [URL(fileURLWithPath: $0)] } ?? []) + References.bibFiles(in: pdfFolder.map { URL(fileURLWithPath: $0) })
    }

    func reloadReferences() {
        let z = zoteroDir.map { URL(fileURLWithPath: $0) }, bibs = bibURLs, docs = docs, support = supportDir
        searchQueue.async {
            let refs = Crossref.apply(References.load(zotero: z, bibFiles: bibs, docs: docs), supportDir: support)
            DispatchQueue.main.async { self.refs = refs; Drafts.shared.renderNow() }
        }
    }

    func chooseBibFile() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowedContentTypes = [.init(filenameExtension: "bib")!]
        p.message = "Choose a BibTeX file, for example one exported from Zotero, Mendeley or EndNote"
        if p.runModal() == .OK, let u = p.url { Access.remember(u, key: "bibFile"); bibFile = u.path }
    }

    /// set when a source changed while an update was running: the update then runs once more with the new sources
    private var indexAgain = false

    func startIndexing() {
        guard let embedder else { return }
        if indexing { indexAgain = true; return }
        let pdfs = pdfFolder.map { URL(fileURLWithPath: $0) }
        let zotero = zoteroDir.map { URL(fileURLWithPath: $0) }
        let notes = notesFolder.map { URL(fileURLWithPath: $0) }
        let excluded = excludedFolders
        indexing = true; progressDone = 0; progressTotal = 0
        let path = indexPath
        indexQueue.async {
            var summary = ""
            do {
                let store = try Store(path: path)
                try store.setMeta("model", embedder.name)
                try store.setMeta("extract", Extract.version)
                let stats = try Indexer.run(store: store, embedder: embedder, pdfs: pdfs, zotero: zotero, notes: notes, exclude: excluded,
                                            progress: { done, total in
                    DispatchQueue.main.async { self.progressDone = done; self.progressTotal = total }
                })
                summary = stats.new == 0 && stats.removed == 0 ? "Up to date" : "\(stats.new) added or changed, \(stats.removed) removed"
                if stats.failed > 0 { summary += ", \(stats.failed) unreadable" }
            } catch {
                summary = "Update failed: \(error)"
            }
            self.searchQueue.async { self.reloadOnQueue() }
            DispatchQueue.main.async {
                self.indexing = false
                self.lastSummary = summary
                self.lastUpdated = Date()
                if self.indexAgain { self.indexAgain = false; self.startIndexing() }
            }
        }
    }

    /// Files were moved inside a source folder: the index, the copy history and saved answers follow them,
    /// so nothing has to be read again (a scanned PDF would be recognised again for minutes).
    func relocate(_ moves: [(from: String, to: String)], done: @escaping () -> Void = {}) {
        let path = indexPath
        searchQueue.async {
            if let store = try? Store(path: path) { for m in moves { try? store.relocate(from: m.from, to: m.to) } }
            self.reloadOnQueue()
            DispatchQueue.main.async {
                var map: [String: String] = [:]
                for m in moves { map[m.from] = m.to }
                self.history = self.history.map { var r = $0; if let n = map[r.path] { r.path = n }; return r }
                if let d = try? JSONEncoder().encode(self.history) { self.defaults.set(d, forKey: "history") }
                Assistant.shared.relocate(map)
                done()
            }
        }
    }

    /// Deletes the index and builds it again from the sources.
    func rebuildIndex() {
        guard !indexing else { return }
        searchQueue.async {
            self.searcher = nil
            for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: self.indexPath + ext) }
            self.reloadOnQueue()
            DispatchQueue.main.async { self.startIndexing() }
        }
    }

    /// Reset Data: deletes the index and leaves it empty. Does not read any source.
    func resetIndex() {
        indexAgain = false
        searchQueue.async {
            self.searcher = nil
            for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: self.indexPath + ext) }
            self.reloadOnQueue()
        }
    }

    // MARK: search

    func search(_ query: String, limit: Int = 12, completion: @escaping ([Hit]) -> Void) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3 else { completion([]); return }
        searchQueue.async {
            let hits = (try? self.searcher?.search(q, mode: "hybrid", limit: limit)) ?? []
            DispatchQueue.main.async { completion(hits) }
        }
    }

    /// Find Sources: matches each sentence of a draft against the library (see Claims).
    func analyzeClaims(_ text: String, completion: @escaping ([Claims.Finding]) -> Void) {
        let docs = self.docs
        searchQueue.async {
            guard let s = self.searcher else { DispatchQueue.main.async { completion([]) }; return }
            let f = Claims.analyze(text: text, searcher: s, hasPDF: { k in docs.contains { $0.citekey == k && !$0.isNote } })
            DispatchQueue.main.async { completion(f) }
        }
    }

    func compareViews(_ hits: [Hit], completion: @escaping ([Disagreement.Pair]) -> Void) {
        searchQueue.async {
            guard let s = self.searcher else { DispatchQueue.main.async { completion([]) }; return }
            let pairs = Disagreement.find(in: hits, vectorOf: { s.vector(of: $0) })
            DispatchQueue.main.async { completion(pairs) }
        }
    }

    /// Map of the library (0.9.0): works placed by what they are about, linked to their nearest neighbours.
    func paperMap(completion: @escaping (PaperMap.Layout) -> Void) {
        searchQueue.async {
            guard let s = self.searcher, let cents = try? s.store.centroids(dim: s.embedder.dim) else {
                DispatchQueue.main.async { completion(PaperMap.Layout(nodes: [], edges: [])) }; return
            }
            let edges = PaperMap.edges(centroids: cents)
            let layout = PaperMap.layout(ids: cents.map { $0.id }, edges: edges)
            DispatchQueue.main.async { completion(layout) }
        }
    }

    /// Two works side by side (0.9.0): the passages of one that say nearly the same as passages of the other.
    func relatedPassages(_ a: Int64, _ b: Int64, completion: @escaping ([(Hit, Hit, Double)]) -> Void) {
        searchQueue.async {
            guard let s = self.searcher else { DispatchQueue.main.async { completion([]) }; return }
            let pa = Array(((try? s.store.passages(docID: a)) ?? []).filter { $0.kind == "text" || $0.kind == "md" }.prefix(80))
            let pb = Array(((try? s.store.passages(docID: b)) ?? []).filter { $0.kind == "text" || $0.kind == "md" }.prefix(80))
            let va = pa.map { s.vector(of: $0.text) }, vb = pb.map { s.vector(of: $0.text) }
            var pairs: [(Hit, Hit, Double)] = []
            for (i, x) in va.enumerated() {
                guard let x else { continue }
                var best = -1.0, bj = -1
                for (j, y) in vb.enumerated() { if let y { let c = PaperMap.cosine(x, y); if c > best { best = c; bj = j } } }
                if bj >= 0 { pairs.append((pa[i], pb[bj], best)) }
            }
            var usedB = Set<Int64>(), out: [(Hit, Hit, Double)] = []
            for p in pairs.sorted(by: { $0.2 > $1.2 }) where !usedB.contains(p.1.chunkID) {
                usedB.insert(p.1.chunkID); out.append(p)
                if out.count == 5 { break }
            }
            DispatchQueue.main.async { completion(out) }
        }
    }

    func context(of hit: Hit, completion: @escaping (PassageContext) -> Void) {
        searchQueue.async {
            let c = (try? Store(path: self.indexPath))?.context(of: hit.chunkID) ?? PassageContext(before: nil, after: nil, marks: [])
            DispatchQueue.main.async { completion(c) }
        }
    }

    func passages(of doc: DocRow, completion: @escaping ([Hit]) -> Void) {
        searchQueue.async {
            let hits = (try? Store(path: self.indexPath).passages(docID: doc.id)) ?? []
            DispatchQueue.main.async { completion(hits) }
        }
    }

    // MARK: citations and copying

    func isNote(_ h: Hit) -> Bool { h.citekey.hasPrefix("note:") }

    func citation(_ h: Hit, format f: String? = nil) -> String {
        if isNote(h) { return "your note" }
        let fmt = f ?? format
        if fmt.hasPrefix("apa"), let c = legalCases[h.path] {
            return Legal.citation(c, page: legalPages[h.chunkID], narrative: fmt == "apa-narrative")
        }
        return Citation.format(f ?? format, citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel, title: h.title)
    }

    func citation(_ d: DocRow) -> String {
        if d.isNote { return "your note" }
        if format.hasPrefix("apa"), let c = legalCases[d.path] { return Legal.citation(c, page: nil, narrative: false) }
        return Citation.format(format, citekey: d.citekey, authors: d.authors, year: d.year, page: nil, title: d.title)
    }

    /// 0 = quote with citation, 1 = citation only, 2 = narrative citation (APA).
    func clipboardText(_ h: Hit, mode: Int) -> String {
        if isNote(h) { return h.text }   // own notes are copied as they are
        switch mode {
        case 1: return citation(h)
        case 2: return format == "apa" ? citation(h, format: "apa-narrative") : citation(h)
        default: return Citation.quote(h.text, citation: citation(h), format: format)
        }
    }

    static let copyMessages = ["Quote and citation copied", "Citation copied", "Narrative citation copied"]

    /// Copies, records it in the history and returns the message to show.
    @discardableResult
    func copy(_ h: Hit, mode: Int) -> String {
        let text = clipboardText(h, mode: mode)
        put(text)
        record(CopyRecord(text: text, title: h.title, citation: citation(h), path: h.path, pageIndex: h.pageIndex, date: Date()))
        return isNote(h) ? "Note text copied" : Library.copyMessages[mode]
    }

    /// Copy Citation on a paper: the citation of the whole work, kept in Copied like the copies made from passages.
    @discardableResult
    func copyCitation(_ d: DocRow) -> String {
        let text = citation(d)
        put(text)
        record(CopyRecord(text: text, title: d.title, citation: text, path: d.path, pageIndex: nil, date: Date()))
        return "Citation copied"
    }

    func copyAgain(_ r: CopyRecord) { put(r.text) }

    private func put(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func record(_ r: CopyRecord) {
        history.insert(r, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        if let d = try? JSONEncoder().encode(history) { defaults.set(d, forKey: "history") }
    }

    func clearHistory() { history = []; defaults.removeObject(forKey: "history") }

    func pasteIntoFrontApp() {
        #if APPSTORE
        return
        #endif
        guard autoPaste, AXIsProcessTrusted() else { return }
        let src = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }

    func requestAccessibilityIfNeeded() {
        if autoPaste && !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
    }

    // MARK: sources

    func chooseFolder(_ prompt: String, key: String) -> String? {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.message = prompt; p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return nil }
        Access.remember(u, key: key)
        return u.path
    }

    /// Leaves a folder out of the index; what was read from it is removed at the next update.
    func excludeFolder() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.allowsMultipleSelection = true
        p.message = "Choose folders Passage must not read, for example interviews or case files"
        guard p.runModal() == .OK else { return }
        for u in p.urls where !excludedFolders.contains(u.path) { excludedFolders.append(u.path) }
        startIndexing()
    }

    func stopExcluding(_ path: String) {
        excludedFolders.removeAll { $0 == path }
        startIndexing()
    }

    func choosePDFFolder() { if let p = chooseFolder("Choose the folder with your PDFs", key: "pdfFolder") { pdfFolder = p; startIndexing() } }

    func chooseZotero() {
        guard let p = chooseFolder("Choose your Zotero data folder (it contains zotero.sqlite)", key: "zoteroDir") else { return }
        guard FileManager.default.fileExists(atPath: p + "/zotero.sqlite") else {
            let a = NSAlert(); a.messageText = "No zotero.sqlite in that folder"
            a.informativeText = "In Zotero, Settings > Advanced > Files and Folders shows the data directory."
            a.runModal(); return
        }
        zoteroDir = p; startIndexing()
    }

    func chooseNotes() {
        if let p = chooseFolder("Choose a folder of notes: Word, RTF, Markdown or text files", key: "notesFolder") { notesFolder = p; startIndexing() }
    }
}
