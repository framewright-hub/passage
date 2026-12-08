import AppKit
import SwiftUI

/// Settings > Library: the AI helper proposes folders for the PDFs or the notes of a source folder. Nothing moves
/// until the student has looked at the proposal and pressed Move Files. Files are only moved, never renamed,
/// overwritten or deleted; the index follows them (no second reading or text recognition), the move is logged
/// and can be undone right from Settings.
enum OrganizeKind: String {
    case pdf, notes
    var title: String { self == .pdf ? "PDF folder" : "Notes folder" }
    var noun: String { self == .pdf ? "PDFs" : "notes" }
    var source: String { self == .pdf ? "folder" : "notes" }
}

struct OrganizeItem: Identifiable, Equatable {
    var id: Int
    var path: String
    var title: String
    var authors: String
    var year: String
    var snippet: String
    var current: String          // folder below the source folder, "" = at the top
    var folder: String           // the proposal; "" = stays where it is
    var include = true
    var fileName: String { (path as NSString).lastPathComponent }
    var moves: Bool { !folder.isEmpty && folder != current }
}

struct OrganizeMove: Codable { var from: String; var to: String }
struct OrganizeLog: Codable { var date: Date; var root: String; var moves: [OrganizeMove]; var created: [String] }

final class Organizer: ObservableObject, @unchecked Sendable {
    static let shared = Organizer()
    enum Phase { case idle, asking, review, moving, done, failed }

    @Published var open = false
    @Published var phase: Phase = .idle
    @Published var kind: OrganizeKind = .pdf
    @Published var items: [OrganizeItem] = []
    @Published var progress = ""
    @Published var message = ""
    @Published var logTick = 0
    private(set) var root = URL(fileURLWithPath: "/")
    private var task: Task<Void, Never>?

    // MARK: start

    func start(_ kind: OrganizeKind, lib: Library) {
        let ai = Assistant.shared
        guard ai.provider != .off else { return }
        guard !lib.indexing else {
            let a = NSAlert(); a.messageText = "Passage is still reading your library"
            a.informativeText = "Wait until the update has finished, then try again."
            a.runModal(); return
        }
        guard let rootPath = kind == .pdf ? lib.pdfFolder : lib.notesFolder else { return }
        let docs = lib.docs.filter {
            $0.source == kind.source && $0.path.hasPrefix(rootPath + "/") && FileManager.default.fileExists(atPath: $0.path)
        }
        guard docs.count >= 2 else {
            let a = NSAlert(); a.messageText = "Not enough files to organize"
            a.informativeText = "Passage found \(docs.count) \(kind.noun) in this folder. Add your files and let the update finish first."
            a.runModal(); return
        }
        guard consent(ai) else { return }
        self.kind = kind
        root = URL(fileURLWithPath: rootPath)
        items = []; message = ""; progress = "Reading titles\u{2026}"
        phase = .asking; open = true
        let client = ai.client, path = lib.indexPath
        if let to = ai.recipient { Activity.shared.record(to: to, "titles and first lines of \(docs.count) files, to suggest folders") }
        task = Task { await propose(docs, rootPath: rootPath, indexPath: path, client: client) }
    }

    /// Titles and the first lines of files leave the Mac when the AI runs elsewhere: say so and ask first.
    private func consent(_ ai: Assistant) -> Bool {
        guard let company = ai.recipient else { return true }
        let key = ai.provider.consentKey("ai.consent.organize", server: ai.customURL, model: ai.model)
        if UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = "Send file titles to \(company)?"
        a.informativeText = "To suggest folders, Passage sends \(company), through \(ai.provider.label), the title, authors, year and file name of each file and its first lines (about 160 characters). Not the whole files. Nothing is moved until you have seen the proposal and pressed Move Files."
        a.addButton(withTitle: "Send and Propose Folders")
        a.addButton(withTitle: "Cancel")
        a.showsSuppressionButton = true
        a.suppressionButton?.title = "Do not ask again for \(company)"
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        if a.suppressionButton?.state == .on { Consents.record(key) }
        return true
    }

    func cancel() { task?.cancel(); task = nil; open = false; phase = .idle }

    // MARK: asking the AI

    static let system = """
    You sort a student's research files into folders by topic.
    Reply with JSON only, no other text: {"assignments":[{"id":1,"folder":"Folder Name"}]}
    Rules:
    - Give every id exactly one folder.
    - Folder names are topics or kinds of source a researcher would use: one to four words, Title Case, in the language of the titles, no slashes or colons.
    - Reuse a folder from "Folders so far" whenever the file fits it. Do not create near duplicates.
    - Make broad folders: about 3 to 12 for a hundred files. Avoid a folder with a single file unless the file clearly belongs nowhere else.
    - When a file is already in a sensible folder ("now in"), keep that name.
    - Use only what the list says. Do not invent details.
    """

    private static func line(_ i: OrganizeItem) -> String {
        var parts = ["\(i.id).", i.title]
        if !i.authors.isEmpty { parts.append(i.authors) }
        if !i.year.isEmpty { parts.append(i.year) }
        var s = parts.joined(separator: " | ") + " | file: \(i.fileName)"
        if !i.current.isEmpty { s += " | now in: \(i.current)" }
        if !i.snippet.isEmpty { s += " | starts: \(i.snippet)" }
        return s
    }

    private func propose(_ docs: [DocRow], rootPath: String, indexPath: String, client: AIClient) async {
        do {
            let built = await Task.detached(priority: .userInitiated) { Organizer.gather(docs, rootPath: rootPath, indexPath: indexPath) }.value
            guard !Task.isCancelled else { return }
            let result = try await Organizer.ask(built, client: client) { text in DispatchQueue.main.async { self.progress = text } }
            await MainActor.run { self.items = result; self.phase = .review }
        } catch is CancellationError {
            return
        } catch {
            await MainActor.run { self.message = "\(error)"; self.phase = .failed }
        }
    }

    /// The files of a source folder with what the AI helper is told about each: title, authors, year, first lines.
    static func gather(_ docs: [DocRow], rootPath: String, indexPath: String) -> [OrganizeItem] {
        let store = try? Store(path: indexPath)
        return docs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }.enumerated().map { n, d in
            let dir = (d.path as NSString).deletingLastPathComponent
            let current = dir == rootPath ? "" : String(dir.dropFirst(rootPath.count + 1))
            let raw = store?.firstText(docID: d.id) ?? ""
            let snippet = String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
            return OrganizeItem(id: n + 1, path: d.path, title: d.title, authors: d.authors.prefix(3).joined(separator: ", "),
                                year: d.year ?? "", snippet: snippet, current: current, folder: "")
        }
    }

    /// Asks in batches that fit the model's window; each batch is told which folders exist so far.
    static func ask(_ built: [OrganizeItem], client: AIClient, progress: (String) -> Void = { _ in }) async throws -> [OrganizeItem] {
        let limit = max(4_000, client.maxPromptCharacters - 3_000)
        var batches: [[OrganizeItem]] = []
        var cur: [OrganizeItem] = [], chars = 0
        for i in built {
            let n = line(i).count + 1
            if !cur.isEmpty && (chars + n > limit || cur.count >= 80) { batches.append(cur); cur = []; chars = 0 }
            cur.append(i); chars += n
        }
        if !cur.isEmpty { batches.append(cur) }

        var canon: [String: String] = [:]   // lower case -> spelling in use
        for i in built where !i.current.isEmpty && !i.current.contains("/") { canon[i.current.lowercased()] = canon[i.current.lowercased()] ?? i.current }
        var proposal: [Int: String] = [:]
        for (n, batch) in batches.enumerated() {
            try Task.checkCancellation()
            progress(batches.count > 1 ? "Asking the AI helper, part \(n + 1) of \(batches.count)\u{2026}" : "Asking the AI helper\u{2026}")
            let known = Array(Set(canon.values)).sorted()
            let prompt = "Folders so far: " + (known.isEmpty ? "none yet" : known.joined(separator: ", ")) + "\n\nFiles:\n" + batch.map(line).joined(separator: "\n")
            var answer = try await client.complete(system: system, prompt: prompt)
            var parsed = parse(answer)
            if parsed == nil {
                answer = try await client.complete(system: system, prompt: prompt + "\n\nReply with the JSON object only.")
                parsed = parse(answer)
            }
            guard let parsed else { throw AIError.failed("The answer could not be read as a list of folders. Try again, or choose another model in Settings > AI Helper.") }
            for (id, raw) in parsed where batch.contains(where: { $0.id == id }) {
                let name = folderName(raw)
                let key = name.lowercased()
                if canon[key] == nil { canon[key] = name }
                proposal[id] = canon[key]
            }
        }
        var out = built
        for k in out.indices { out[k].folder = proposal[out[k].id] ?? "" }
        return out
    }

    static func parse(_ answer: String) -> [Int: String]? {
        guard let a = answer.firstIndex(of: "{"), let b = answer.lastIndex(of: "}"), a < b,
              let data = String(answer[a...b]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["assignments"] as? [[String: Any]] else { return nil }
        var out: [Int: String] = [:]
        for e in list {
            let id = (e["id"] as? Int) ?? (e["id"] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: ". "))) } ?? (e["id"] as? Double).map { Int($0) }
            if let id, let f = e["folder"] as? String { out[id] = f }
        }
        return out.isEmpty ? nil : out
    }

    /// A name that is safe as one folder inside the source folder.
    static func folderName(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: "\u{2014}", with: "-").replacingOccurrences(of: "\u{2013}", with: "-")
        t = String(t.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        if t.count > 60 { t = String(t.prefix(60)).trimmingCharacters(in: .whitespaces) }
        return t.isEmpty ? "Other" : t
    }

    // MARK: editing the proposal

    var folders: [String] { Array(Set(items.map(\.folder).filter { !$0.isEmpty })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    var moveCount: Int { items.filter { $0.include && $0.moves }.count }
    var staying: Int { items.count - moveCount }

    func rename(_ old: String, to new: String) {
        let name = Self.folderName(new)
        guard name != old else { return }
        // renaming onto an existing proposed folder merges the two
        let target = folders.first { $0.lowercased() == name.lowercased() && $0 != old } ?? name
        for k in items.indices where items[k].folder == old { items[k].folder = target }
    }

    func setFolder(_ id: Int, _ folder: String) {
        if let k = items.firstIndex(where: { $0.id == id }) { items[k].folder = folder }
    }

    func setInclude(_ id: Int, _ on: Bool) {
        if let k = items.firstIndex(where: { $0.id == id }) { items[k].include = on }
    }

    // MARK: moving

    private func logURL(_ kind: OrganizeKind, lib: Library) -> URL { lib.supportDir.appendingPathComponent("organize-\(kind.rawValue).json") }
    func hasLog(_ kind: OrganizeKind) -> Bool {
        _ = logTick
        return FileManager.default.fileExists(atPath: logURL(kind, lib: Library.shared).path)
    }

    /// Moves the files into their folders below `root`. Never renames, overwrites or deletes: a name that is taken gets a number.
    static func moveFiles(_ items: [OrganizeItem], root: URL) -> (moves: [OrganizeMove], created: [String], failed: Int) {
        let fm = FileManager.default
        var moves: [OrganizeMove] = [], created: [String] = []
        var failed = 0
        for it in items where it.include && it.moves {
            // a folder is always one plain name directly inside the source folder
            let plain = !it.folder.contains("/") && !it.folder.contains("\\") && it.folder != "." && it.folder != ".." && !it.folder.hasPrefix(".")
            let dir = root.appendingPathComponent(it.folder, isDirectory: true)
            guard plain, fm.fileExists(atPath: it.path) else { failed += 1; continue }
            if !fm.fileExists(atPath: dir.path) {
                do { try fm.createDirectory(at: dir, withIntermediateDirectories: false); created.append(dir.path) } catch { failed += 1; continue }
            }
            let src = URL(fileURLWithPath: it.path)
            let stem = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
            var dest = dir.appendingPathComponent(src.lastPathComponent)
            var n = 1
            while fm.fileExists(atPath: dest.path) {
                n += 1
                dest = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            }
            do { try fm.moveItem(at: src, to: dest); moves.append(OrganizeMove(from: src.path, to: dest.path)) } catch { failed += 1 }
        }
        return (moves, created, failed)
    }

    /// The reverse of a log: files go back where they were when that place is free; folders the move created go when empty.
    static func putBack(_ log: OrganizeLog) -> [OrganizeMove] {
        let fm = FileManager.default
        var back: [OrganizeMove] = []
        for m in log.moves.reversed() where fm.fileExists(atPath: m.to) && !fm.fileExists(atPath: m.from) {
            try? fm.createDirectory(at: URL(fileURLWithPath: m.from).deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(atPath: m.to, toPath: m.from)) != nil { back.append(OrganizeMove(from: m.to, to: m.from)) }
        }
        for dir in log.created {
            let rest = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0 != ".DS_Store" }
            if rest.isEmpty { try? fm.removeItem(atPath: dir) }
        }
        return back
    }

    func apply(lib: Library) {
        phase = .moving
        let (moves, created, failed) = Organizer.moveFiles(items, root: root)
        if !moves.isEmpty {
            let log = OrganizeLog(date: Date(), root: root.path, moves: moves, created: created)
            if let d = try? JSONEncoder().encode(log) { try? d.write(to: logURL(kind, lib: lib), options: .atomic) }
        }
        logTick += 1
        let kindNow = kind
        lib.relocate(moves.map { ($0.from, $0.to) }) {
            lib.startIndexing()
            let folders = Set(moves.map { ($0.to as NSString).deletingLastPathComponent }).count
            var text = "\(moves.count) \(moves.count == 1 ? "file" : "files") moved into \(folders) \(folders == 1 ? "folder" : "folders")."
            if failed > 0 { text += " \(failed) could not be moved and stayed where they were." }
            text += " Your \(kindNow.noun) were not renamed, changed or deleted, and the library did not have to be read again."
            self.message = text
            self.phase = .done
        }
    }

    /// Puts the files of the last move back and removes the folders that move created, if they are empty.
    func undo(_ kind: OrganizeKind, lib: Library) {
        let url = logURL(kind, lib: lib)
        guard let d = try? Data(contentsOf: url), let log = try? JSONDecoder().decode(OrganizeLog.self, from: d) else { return }
        let a = NSAlert()
        a.messageText = "Put \(log.moves.count) files back?"
        a.informativeText = "Passage moves them back to where they were before the last Organize with AI (\(log.date.formatted(date: .abbreviated, time: .shortened))). Files you moved or renamed since then stay where they are."
        a.addButton(withTitle: "Put Files Back"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let back = Organizer.putBack(log)
        try? FileManager.default.removeItem(at: url)
        logTick += 1
        lib.relocate(back.map { ($0.from, $0.to) }) { lib.startIndexing() }
    }
}

// MARK: - Sheet

struct OrganizeSheet: View {
    @ObservedObject var o: Organizer
    @ObservedObject var lib: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch o.phase {
            case .idle, .asking:
                Text("Organize \(o.kind.title)").font(.title3.weight(.semibold))
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(o.progress) }
                Text("Passage is asking the AI helper for folder names. Nothing is moved yet.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                HStack { Spacer(); Button("Cancel") { o.cancel() }.keyboardShortcut(.cancelAction) }
            case .review: review
            case .moving:
                Text("Moving files\u{2026}").font(.title3.weight(.semibold))
                ProgressView()
                Spacer()
            case .done:
                Label("Done", systemImage: "checkmark.circle.fill").font(.title3.weight(.semibold)).foregroundStyle(Appearance.shared.success)
                Text(o.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button("Undo This Move") { o.open = false; o.undo(o.kind, lib: lib) }
                    Spacer()
                    Button("Close") { o.open = false; o.phase = .idle }.keyboardShortcut(.defaultAction)
                }
            case .failed:
                Label("No folders were proposed", systemImage: "exclamationmark.triangle.fill").font(.title3.weight(.semibold)).foregroundStyle(.orange)
                Text(o.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack { Spacer(); Button("Close") { o.open = false; o.phase = .idle }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding(18)
        .frame(width: 660, height: 560)
    }

    @ViewBuilder private var review: some View {
        Text("Proposed folders for your \(o.kind.noun)").font(.title3.weight(.semibold))
        Text("Nothing has moved yet. Inside \((o.root.path as NSString).abbreviatingWithTildeInPath), \(o.moveCount) \(o.moveCount == 1 ? "file would move" : "files would move") into \(o.folders.count) \(o.folders.count == 1 ? "folder" : "folders"). Change a name, move a file to another folder or untick it to leave it where it is.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(o.folders, id: \.self) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill").foregroundStyle(Appearance.shared.accent)
                            FolderNameField(name: f, o: o).id(f)
                            Text("\(o.items.filter { $0.folder == f }.count)").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(o.items.filter { $0.folder == f }) { it in row(it) }
                    }
                }
                let stay = o.items.filter { $0.folder.isEmpty }
                if !stay.isEmpty {
                    Text("\(stay.count) \(stay.count == 1 ? "file stays" : "files stay") where \(stay.count == 1 ? "it is" : "they are"): the AI helper gave no folder for \(stay.count == 1 ? "it" : "them").")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.trailing, 8)
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
        .padding(.vertical, 2)
        Text(o.kind == .notes
             ? "Notes that link to each other by name keep working. Links written as a file path would need to be updated."
             : "Files are only moved: not renamed, changed or deleted. Citation keys and highlights stay as they are. You can undo this move in Settings.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Cancel") { o.cancel() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Move \(o.moveCount) \(o.moveCount == 1 ? "File" : "Files")") { o.apply(lib: lib) }
                .keyboardShortcut(.defaultAction).disabled(o.moveCount == 0)
        }
    }

    private func row(_ it: OrganizeItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(get: { it.include }, set: { o.setInclude(it.id, $0) })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(it.title).lineLimit(1)
                Text(it.fileName + (it.current.isEmpty ? "" : "  \u{00B7}  now in \(it.current)")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .opacity(it.include ? 1 : 0.5)
            Spacer(minLength: 6)
            Menu {
                ForEach(o.folders, id: \.self) { f in
                    Button(f) { o.setFolder(it.id, f) }.disabled(f == it.folder)
                }
                Divider()
                Button("Stay where it is") { o.setFolder(it.id, "") }
            } label: { Text("Folder") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.leading, 22)
    }
}

/// A folder name that can be edited; Return applies it.
struct FolderNameField: View {
    let name: String
    @ObservedObject var o: Organizer
    @State private var text: String

    init(name: String, o: Organizer) {
        self.name = name; self.o = o
        _text = State(initialValue: name)
    }

    var body: some View {
        TextField("Folder name", text: $text)
            .textFieldStyle(.plain).font(.callout.weight(.semibold))
            .onSubmit { o.rename(name, to: text) }
            .help("Edit the name and press Return")
    }
}
