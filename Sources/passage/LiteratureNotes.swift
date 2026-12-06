import AppKit
import Combine

/// Literature notes in a folder the student chooses, usually an Obsidian vault (see LiteratureNote for the format).
/// A note is written when the student asks for it. Notes that exist are kept up to date when highlights, the
/// reading list or the matrix change, if the student leaves that on. Passage never creates notes on its own.
final class LiteratureNotes: ObservableObject {
    static let shared = LiteratureNotes()

    @Published var folder: String?
    @Published var keepUpdated: Bool { didSet { UserDefaults.standard.set(keepUpdated, forKey: "litNotes.keepUpdated") } }
    /// the last result, shown in Settings
    @Published var status = ""

    private let queue = DispatchQueue(label: "passage.notes", qos: .utility)
    private var bag = Set<AnyCancellable>()

    enum Outcome { case created(URL), updated(URL), unchanged(URL), notPassage(URL), failed(String) }

    private init() {
        keepUpdated = UserDefaults.standard.object(forKey: "litNotes.keepUpdated") as? Bool ?? true
        folder = Access.restore("litNotesFolder")?.path ?? UserDefaults.standard.string(forKey: "litNotesFolder")
    }

    /// Keeps existing notes current after indexing and after changes to the reading list or matrix.
    func start(lib: Library) {
        Publishers.Merge(lib.$annotations.dropFirst().map { _ in () }, Study.shared.$entries.dropFirst().map { _ in () })
            .debounce(for: .seconds(3), scheduler: RunLoop.main)
            .sink { [weak self] _ in guard let self, self.keepUpdated, self.folder != nil else { return }; self.updateAll(lib: lib, quiet: true) }
            .store(in: &bag)
    }

    // MARK: folder

    @discardableResult
    func chooseFolder() -> Bool {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false; p.canCreateDirectories = true
        p.message = "Choose the folder for your literature notes: an Obsidian vault, or a folder inside it"
        p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return false }
        Access.remember(u, key: "litNotesFolder")
        UserDefaults.standard.set(u.path, forKey: "litNotesFolder")
        folder = u.path
        status = ""
        return true
    }

    func forgetFolder() {
        Access.forget("litNotesFolder")
        UserDefaults.standard.removeObject(forKey: "litNotesFolder")
        folder = nil; status = ""
    }

    // MARK: writing

    /// Everything a note needs, read on the main thread; the files are written on a background queue.
    private struct Snapshot {
        var docs: [DocRow]
        var annotations: [String: [Hit]]
        var refs: [String: RefMeta]
        var study: [String: StudyEntry]
        var indexPath: String
    }

    private func snapshot(_ lib: Library) -> Snapshot {
        Snapshot(docs: lib.docs.filter { !$0.isNote && !$0.citekey.isEmpty },
                 annotations: Dictionary(grouping: lib.annotations, by: \.path),
                 refs: lib.refs, study: Study.shared.entries, indexPath: lib.indexPath)
    }

    /// One paper's note, written or brought up to date, then shown in Obsidian (or Finder).
    func write(_ doc: DocRow, lib: Library, done: @escaping (Outcome) -> Void) {
        guard folder != nil || chooseFolder(), let folder else { return }
        let snap = snapshot(lib)
        queue.async {
            let root = URL(fileURLWithPath: folder)
            let existing = Self.notes(in: root)[doc.citekey]
            let zkeys = (try? Store(path: snap.indexPath).zoteroKeys()) ?? [:]
            let input = Self.input(doc.citekey, snap, zkeys)
            let url = existing ?? root.appendingPathComponent(LiteratureNote.fileName(doc.citekey))
            let outcome = input.map { Self.save($0, to: url) } ?? .failed("This paper is no longer in your library.")
            DispatchQueue.main.async { done(outcome) }
        }
    }

    /// Brings every note Passage wrote in the folder up to date. Never creates a note.
    func updateAll(lib: Library, quiet: Bool = false) {
        guard let folder else { return }
        let snap = snapshot(lib)
        queue.async {
            let notes = Self.notes(in: URL(fileURLWithPath: folder))
            let zkeys = (try? Store(path: snap.indexPath).zoteroKeys()) ?? [:]
            var updated = 0, current = 0, gone = 0, failed = 0
            for (key, url) in notes {
                guard let input = Self.input(key, snap, zkeys) else { gone += 1; continue }
                switch Self.save(input, to: url) {
                case .updated: updated += 1
                case .unchanged: current += 1
                default: failed += 1
                }
            }
            var parts = [notes.count == 1 ? "1 note" : "\(notes.count) notes", "\(updated) updated"]
            if gone > 0 { parts.append("\(gone) for papers no longer in the library, left as they are") }
            if failed > 0 { parts.append("\(failed) could not be written") }
            let line = parts.joined(separator: ", ") + " (" + Date().formatted(date: .omitted, time: .shortened) + ")"
            DispatchQueue.main.async { if !quiet || updated > 0 || failed > 0 || self.status.isEmpty { self.status = line } }
        }
    }

    private static func input(_ key: String, _ s: Snapshot, _ zkeys: [Int64: String]) -> LiteratureNote.Input? {
        let docs = s.docs.filter { $0.citekey == key }   // a Zotero item with two PDFs is one note
        guard let doc = docs.first else { return nil }
        let ref = s.refs[key]
        let full = ref.flatMap { $0.source == "index" ? nil : $0 }
        let entry = s.study[key] ?? StudyEntry()
        let highlights = docs.flatMap { s.annotations[$0.path] ?? [] }.map {
            LiteratureNote.Highlight(kind: $0.kind, text: $0.text, comment: $0.comment, pageLabel: $0.pageLabel, pageIndex: $0.pageIndex)
        }
        return LiteratureNote.Input(
            citekey: key, title: full?.title ?? doc.title,
            authors: full.map { $0.authors.map(References.person) } ?? doc.authors,
            year: full?.year ?? doc.year, doi: full?.doi,
            journal: full?.type == "article" ? full?.container : nil,
            reference: full.map { References.entry($0) },
            zoteroKey: docs.lazy.compactMap { zkeys[$0.id] }.first,
            status: entry.status, due: entry.due,
            sample: entry.sample, method: entry.method, findings: entry.findings,
            highlights: highlights)
    }

    private static func save(_ input: LiteratureNote.Input, to url: URL) -> Outcome {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            guard let old = try? String(contentsOf: url, encoding: .utf8) else { return .failed("Cannot read \(url.lastPathComponent).") }
            guard let new = LiteratureNote.update(old, with: input) else { return .notPassage(url) }
            if new == old { return .unchanged(url) }
            do { try new.write(to: url, atomically: true, encoding: .utf8); return .updated(url) }
            catch { return .failed("Cannot write \(url.lastPathComponent): \(error.localizedDescription)") }
        }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LiteratureNote.create(input).write(to: url, atomically: true, encoding: .utf8)
            return .created(url)
        } catch { return .failed("Cannot write \(url.lastPathComponent): \(error.localizedDescription)") }
    }

    /// Notes Passage wrote, by citation key, wherever they are in the folder (students move notes around a vault).
    static func notes(in root: URL) -> [String: URL] {
        var out: [String: URL] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return out }
        for case let u as URL in e where u.pathExtension.lowercased() == "md" {
            guard let s = try? String(contentsOf: u, encoding: .utf8), let key = LiteratureNote.citekey(ofNote: s) else { continue }
            if out[key] == nil { out[key] = u }
        }
        return out
    }

    // MARK: showing

    /// What the student sees after asking for a note: the note itself, or why it was not written.
    static func report(_ o: Outcome, model: MainModel) {
        func alert(_ title: String, _ text: String) {
            let a = NSAlert(); a.messageText = title; a.informativeText = text
            if let w = NSApp.keyWindow { a.beginSheetModal(for: w) } else { a.runModal() }
        }
        switch o {
        case .created(let u): model.show(flash: "Literature note written"); show(u)
        case .updated(let u): model.show(flash: "Literature note updated"); show(u)
        case .unchanged(let u): model.show(flash: "Literature note is up to date"); show(u)
        case .notPassage(let u):
            alert("\(u.lastPathComponent) was not written by Passage",
                  "A note with this name is already in your notes folder. Passage left it as it is. Rename that file, or choose another folder in Settings, Library.")
        case .failed(let m): alert("The literature note could not be written", m)
        }
    }

    /// Opens the note in Obsidian when it is inside a vault and Obsidian is installed, else shows it in Finder.
    static func show(_ url: URL) {
        if vaultRoot(of: url) != nil, NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian") != nil {
            var c = URLComponents(); c.scheme = "obsidian"; c.host = "open"
            c.queryItems = [URLQueryItem(name: "path", value: url.path)]
            if let link = c.url { NSWorkspace.shared.open(link); return }
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func vaultRoot(of url: URL) -> URL? {
        var dir = url.deletingLastPathComponent()
        while dir.path != "/" {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".obsidian").path, isDirectory: &isDir), isDir.boolValue { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }
}
