import Foundation
import Combine

/// The iPad app's library: the folders the student chose, the index on this device, search and copying.
/// Index, search, citations and links come from PassageCore, the same code as the Mac app.
@MainActor
final class MobileLibrary: ObservableObject {
    enum Source: String, CaseIterable { case pdfs, notes, bib }

    @Published private(set) var folders: [Source: URL] = [:]
    @Published private(set) var docs: [DocRow] = []
    @Published private(set) var counts: (docs: Int64, chunks: Int64) = (0, 0)
    /// Progress, status line and problem live in their own object: only the views that show them (the status card,
    /// Settings, Library) observe it. When they were published here, every file read re-rendered the sidebar and
    /// the lists, and a tap that landed during a re-render was lost (found on an iPad Air while it indexed).
    let progress = IndexProgress()
    var indexing: (done: Int, total: Int)? {
        get { progress.indexing }
        set { progress.indexing = newValue }
    }
    var status: String {
        get { progress.status }
        set { progress.status = newValue }
    }
    var problem: String? {
        get { progress.problem }
        set { progress.problem = newValue }
    }
    /// The last update: how many files were read, left as they were, moved with their folder, or removed.
    @Published private(set) var lastStats: IndexStats?
    @Published private(set) var lastMoved = 0
    @Published private(set) var copied: [CopyEntry] = []
    @Published var usingSample = false
    /// The folder literature notes are written to (an Obsidian vault or any folder).
    @Published private(set) var vault: URL?

    struct CopyEntry: Identifiable, Codable, Hashable {
        var id = UUID()
        var text: String
        var title: String
        var date: Date
    }

    let supportDir: URL
    /// Reading list and literature matrix (study.json).
    let study: MobileStudy
    let drafts: MobileDrafts
    let tasks: MobileTasks
    let assistant = MobileAssistant()
    /// Find Online (Crossref)
    let lookup: MobileLookup
    private let work = DispatchQueue(label: "passage.library", qos: .userInitiated)
    // The store, embedder and searcher are only touched on `work`.
    nonisolated(unsafe) private var store: Store?
    nonisolated(unsafe) private var searcher: Searcher?
    private var pendingIndex = false

    /// `supportDir` is given by the tests; their drafts then go next to it, never to the documents of the Mac running them.
    init(supportDir: URL? = nil) {
        let base = supportDir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Passage")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var url = base
        var values = URLResourceValues(); values.isExcludedFromBackup = true   // the index can be rebuilt from the papers
        try? url.setResourceValues(values)
        self.supportDir = base
        study = MobileStudy(supportDir: base)
        drafts = MobileDrafts(folder: supportDir.map { $0.deletingLastPathComponent().appendingPathComponent("Drafts") })
        tasks = MobileTasks(supportDir: base)
        lookup = MobileLookup(supportDir: base)
        for s in Source.allCases { if let u = Access.restore("mobile.\(s.rawValue)") { folders[s] = u } }
        usingSample = UserDefaults.standard.bool(forKey: "mobile.sample")
        vault = Access.restore("mobile.vault")
        if usingSample {
            applySampleFolders()
            // a sample installed before the reading list existed gets its plan once
            if UserDefaults.standard.stringArray(forKey: "mobile.sampleStudyKeys") == nil {
                study.seedSample(from: Self.sampleRoot.appendingPathComponent("study.json"))
            }
        }
        copied = (UserDefaults.standard.data(forKey: "mobile.copied")).flatMap { try? JSONDecoder().decode([CopyEntry].self, from: $0) } ?? []
        drafts.references = { [unowned self] in self.references() }
        drafts.runCheck = { [unowned self] text, refs in await self.checkDraft(text, refs: refs) }
        lookup.references = { [unowned self] in self.references() }
        // details kept from Crossref change citations, reference entries and the drafts' reference lists
        lookup.changed = { [unowned self] in self.objectWillChange.send(); self.drafts.libraryChanged() }
        // a sample installed before drafts existed on the iPad gets its drafts once
        if usingSample && UserDefaults.standard.stringArray(forKey: "mobile.sampleDraftsAdded") == nil {
            drafts.seedSample(from: Self.sampleRoot.appendingPathComponent("Drafts"))
        }
        tasks.start(library: self)
    }

    var indexPath: String { supportDir.appendingPathComponent("index.sqlite").path }
    var hasLibrary: Bool { folders[.pdfs] != nil || usingSample }

    /// The search model inside the app bundle (model/weights.bin, weights.json, tokenizer.json).
    /// PASSAGE_MODEL points tests at the model folder in the repository.
    nonisolated static var modelDir: URL? {
        if let p = ProcessInfo.processInfo.environment["PASSAGE_MODEL"], !p.isEmpty { return URL(fileURLWithPath: p) }
        return Bundle.main.url(forResource: "model", withExtension: nil)
    }

    // MARK: Sources

    func choose(_ source: Source, url: URL) { choose([source: url]) }

    /// Several sources at once, read in one update.
    func choose(_ choices: [Source: URL]) {
        for (source, url) in choices {
            Access.remember(url, key: "mobile.\(source.rawValue)")
            folders[source] = url
        }
        if choices[.pdfs] != nil { usingSample = false; UserDefaults.standard.set(false, forKey: "mobile.sample") }
        update()
    }

    func forget(_ source: Source) {
        Access.forget("mobile.\(source.rawValue)")
        folders[source] = nil
        update()
    }

    /// Copies the fictional sample library from the app bundle into the app's documents and indexes it.
    func useSample() {
        guard let bundled = Bundle.main.url(forResource: SampleFolder.name, withExtension: nil) else {
            problem = "The sample library is missing from this build."; return
        }
        if !FileManager.default.fileExists(atPath: Self.sampleRoot.path) { try? FileManager.default.copyItem(at: bundled, to: Self.sampleRoot) }
        applySampleFolders()
        study.seedSample(from: Self.sampleRoot.appendingPathComponent("study.json"))
        drafts.seedSample(from: Self.sampleRoot.appendingPathComponent("Drafts"))
        usingSample = true
        UserDefaults.standard.set(true, forKey: "mobile.sample")
        update()
    }

    /// The sample library's copy in the app's documents (Files, On My iPad, Passage).
    static var sampleRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(SampleFolder.name)
    }

    private func applySampleFolders() {
        folders[.pdfs] = Self.sampleRoot.appendingPathComponent("Papers")
        folders[.notes] = Self.sampleRoot.appendingPathComponent("Notes")
        folders[.bib] = Self.sampleRoot.appendingPathComponent("Papers/sample.bib")
    }

    func chooseVault(_ url: URL) { Access.remember(url, key: "mobile.vault"); vault = url }
    func forgetVault() { Access.forget("mobile.vault"); vault = nil }

    /// Runs `body` with the store on the library queue; nil when the index is not open yet.
    func withStore<T>(_ body: @escaping (Store) throws -> T) async -> T? {
        await withCheckedContinuation { cont in
            work.async { [weak self] in
                guard let store = self?.store else { cont.resume(returning: nil); return }
                cont.resume(returning: try? body(store))
            }
        }
    }

    // MARK: Index

    /// Reads new and changed files. Searching works while it runs; a second request while running runs once more after.
    func update() {
        if indexing != nil { pendingIndex = true; return }
        guard let model = Self.modelDir else { problem = "The search model is missing from this build."; return }
        let pdfs = folders[.pdfs], notes = folders[.notes], path = indexPath
        indexing = (0, 0); status = "Reading your papers"
        let skippedWord = Self.wordNotesSkipped(in: notes)
        work.async { [weak self] in
            do {
                let store = try self?.store ?? Store(path: path)
                let moved = try Self.followMovedFolders(store: store, pdfs: pdfs, notes: notes)
                let embedder = try Embedder(model: model.path)
                let stats = try Indexer.run(store: store, embedder: embedder, pdfs: pdfs, zotero: nil, notes: notes,
                                            progress: { done, total in
                    Task { @MainActor in self?.progress.indexing = (done, total) }
                })
                let searcher = Searcher(store: store, embedder: embedder)
                let docs = (try? store.listDocs()) ?? []
                let c = try store.counts()
                self?.store = store; self?.searcher = searcher
                Task { @MainActor in
                    guard let self else { return }
                    // assign only what changed, so an update that found nothing new re-renders nothing
                    if self.docs != docs { self.docs = docs; self.drafts.libraryChanged() }
                    if self.counts != (c.docs, c.chunks) { self.counts = (c.docs, c.chunks) }
                    self.indexing = nil; self.problem = nil
                    self.lastStats = stats; self.lastMoved = moved
                    let failed = max(0, stats.failed - skippedWord)
                    var parts: [String] = []
                    if failed > 0 { parts.append("\(failed) files could not be read") }
                    if skippedWord > 0 { parts.append("\(skippedWord) old Word (.doc) notes are not read on iPad; save them as .docx") }
                    self.status = parts.isEmpty ? "Index on this iPad, up to date" : parts.joined(separator: ". ")
                    if self.pendingIndex { self.pendingIndex = false; self.update() }
                }
            } catch {
                Task { @MainActor in
                    self?.indexing = nil
                    self?.problem = "The library could not be opened."
                    NSLog("Passage index: \(error)")
                }
            }
        }
    }

    /// Reads every document again: the index files are removed and built anew. Papers, notes and Copied are not touched.
    func rebuild() {
        guard indexing == nil else { return }
        let path = indexPath
        work.async { [weak self] in
            self?.searcher = nil; self?.store = nil
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            Task { @MainActor in self?.docs = []; self?.counts = (0, 0); self?.update() }
        }
    }

    /// The index keeps full paths, like the Mac's. On iPadOS the app's own folders move when the app is reinstalled or
    /// updated, and a folder from the document picker can resolve to a new path. The folder each source was read from is
    /// kept in the index's meta table; when it has moved, the documents under it move with it before the update, so they
    /// count as unchanged instead of being read again. Runs on the library queue. Returns how many documents moved.
    nonisolated static func followMovedFolders(store: Store, pdfs: URL?, notes: URL?) throws -> Int {
        var moved = 0
        for (key, url) in [("root.pdfs", pdfs), ("root.notes", notes)] {
            guard let url else { continue }
            let now = canonicalPath(url)
            if let before = store.meta(key), before != now {
                moved += try store.relocateFolder(from: before, to: now)
            }
            try store.setMeta(key, now)
        }
        return moved
    }

    /// The folder's path in the form the file system reports for the files in it. Folders under /var are listed with
    /// /private/var paths (it is a symbolic link), and the app's own folders on an iPad are under /var, so the plain path
    /// would never match the stored ones. Foundation's resolvingSymlinksInPath drops /private, so realpath(3) is used.
    nonisolated static func canonicalPath(_ url: URL) -> String {
        let p = url.standardizedFileURL.path
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    /// Old binary Word notes (.doc): the iPad reads .docx, .odt and .rtf (Extract.wordText) but not these.
    /// Counted so the status can say why.
    nonisolated static func wordNotesSkipped(in notes: URL?) -> Int {
        #if os(iOS)
        guard let notes, let e = FileManager.default.enumerator(at: notes, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles]) else { return 0 }
        return e.compactMap { $0 as? URL }.filter {
            $0.pathExtension.lowercased() == "doc" && !$0.lastPathComponent.hasPrefix("~$")
        }.count
        #else
        return 0
        #endif
    }

    // MARK: Search

    /// Hybrid search off the main thread; nil when the index is not ready.
    func search(_ query: String, filter: String) async -> [Hit]? {
        let q = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !q.isEmpty else { return [] }
        return await withCheckedContinuation { cont in
            work.async { [weak self] in
                guard let searcher = self?.searcher else { cont.resume(returning: nil); return }
                let hits = (try? searcher.search(q, mode: "hybrid", limit: 60)) ?? []
                cont.resume(returning: hits.filter { MobileLibrary.matches($0, filter: filter) })
            }
        }
    }

    nonisolated static func matches(_ h: Hit, filter: String) -> Bool {
        switch filter {
        case "papers": return h.kind == "text"
        case "highlights": return h.kind == "highlight" || h.kind == "comment"
        case "notes": return h.citekey.hasPrefix("note:")
        default: return true
        }
    }

    // MARK: Citations and copying

    enum CopyMode: Int { case quote, citation, narrative }

    static func isNote(_ h: Hit) -> Bool { h.citekey.hasPrefix("note:") }

    /// The citation style chosen in Settings, Citations ("apa", "pandoc", "latex"), shared with the Mac's key.
    nonisolated static var format: String { UserDefaults.standard.string(forKey: StyleSpec.Key.citationFormat) ?? "apa" }

    /// A narrative citation exists in APA only; other styles give their one form.
    static func citation(_ h: Hit, narrative: Bool = false) -> String {
        if isNote(h) { return "your note" }
        let f = format
        return Citation.format(narrative && f == "apa" ? "apa-narrative" : f, citekey: h.citekey, authors: h.authors,
                               year: h.year, page: h.pageLabel, title: h.title)
    }

    static func citation(_ d: DocRow) -> String {
        Citation.format(format, citekey: d.citekey, authors: d.authors, year: d.year, page: nil, title: d.title)
    }

    /// The same text the Mac app puts on the clipboard for each kind of copy (Library.clipboardText).
    static func text(_ h: Hit, mode: CopyMode) -> String {
        if isNote(h) { return h.text }
        switch mode {
        case .quote: return Citation.quote(h.text, citation: citation(h), format: format)
        case .citation: return citation(h)
        case .narrative: return citation(h, narrative: true)
        }
    }

    /// Copies to the pasteboard, keeps it in Copied and returns the message for the toast.
    @discardableResult
    func copy(_ h: Hit, mode: CopyMode) -> String {
        let t = Self.text(h, mode: mode)
        Pasteboard.put(t)
        copied.insert(CopyEntry(text: t, title: h.title, date: Date()), at: 0)
        if copied.count > 200 { copied.removeLast(copied.count - 200) }
        UserDefaults.standard.set(try? JSONEncoder().encode(copied), forKey: "mobile.copied")
        if Self.isNote(h) { return "Note text copied" }
        return ["Quote and citation copied", "Citation copied", "Narrative citation copied"][mode.rawValue]
    }
}

enum SampleFolder { static let name = "Passage Sample Library" }

@MainActor
final class IndexProgress: ObservableObject {
    @Published var indexing: (done: Int, total: Int)?
    @Published var status = ""
    @Published var problem: String?
}
