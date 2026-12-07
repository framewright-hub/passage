import AppKit
import SwiftUI
import PDFKit
import Combine

// MARK: - Drafts on disk

/// Drafts are plain Markdown files in a folder the student can open with any editor or put in Git.
/// Citations use the Pandoc form, so the same file also works with Pandoc, Quarto or Zettlr:
/// [@key, p. 5] parenthetical, [@a; @b] several works, @key or @key [p. 5] narrative.
final class Drafts: ObservableObject {
    static let shared = Drafts()
    struct Item: Identifiable, Hashable { var url: URL; var title: String; var modified: Date; var id: URL { url } }

    @Published var items: [Item] = []
    @Published var selected: URL? { didSet { if selected != oldValue { load() } } }
    @Published var text = "" { didSet { if !loading { if !restoring { record(oldValue) }; scheduleSave(); scheduleRender() } } }
    /// The draft as it was opened or at the last Save; Revert goes back to it.
    @Published var checkpoint = ""
    @Published var canUndo = false
    @Published var canRedo = false
    private var undoStack: [String] = [], redoStack: [String] = []
    private var lastChange = Date.distantPast
    private var restoring = false
    var dirty: Bool { text != checkpoint }
    @Published var pdf: Data?
    @Published var problems: [String] = []
    @Published var savedAt: Date?
    @Published var checkItems: [CheckItem] = []
    @Published var checking = false

    /// "text" (Markdown with an Insert menu) or "visual" (paper details as a form, blocks to drag).
    @Published var mode: String = ProcessInfo.processInfo.environment["PASSAGE_DRAFT_MODE"]   // used for testing
        ?? UserDefaults.standard.string(forKey: "drafts.mode") ?? "text" {
        didSet { UserDefaults.standard.set(mode, forKey: "drafts.mode") }
    }

    /// Set by the open editor; inserts at the cursor.
    var insertAtCursor: ((String) -> Void)?
    /// Text editor only: select a range, and wrap the selection (before, after, text used when nothing is selected).
    var selectInEditor: ((NSRange) -> Void)?
    var wrapSelection: ((String, String, String) -> Void)?
    /// Visual editor only: scroll to the block that holds the text and mark it.
    var revealBlock: ((String) -> Void)?
    private var revealLast: (anchor: String, from: Int)?
    private var loading = false
    private var saveWork: DispatchWorkItem?
    private var renderWork: DispatchWorkItem?

    private lazy var chosenFolder: URL? = Access.restore("drafts")

    /// A folder the user chose, else Documents/Passage Drafts (inside the app's container in the App Store build).
    var folder: URL {
        let d = ProcessInfo.processInfo.environment["PASSAGE_DRAFTS_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }   // used for testing
            ?? chosenFolder
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Passage Drafts")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private init() { refresh() }

    func chooseFolder() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = "Choose where your drafts are kept"; p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return }
        Access.remember(u, key: "drafts"); chosenFolder = u; selected = nil; refresh(); objectWillChange.send()
    }

    func resetFolder() { Access.forget("drafts"); chosenFolder = nil; selected = nil; refresh(); objectWillChange.send() }

    func refresh() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        items = urls.filter { ["md", "markdown"].contains($0.pathExtension.lowercased()) }.map { u in
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let body = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            return Item(url: u, title: Manuscript.parse(body).meta["title"] ?? u.deletingPathExtension().lastPathComponent, modified: m)
        }.sorted { $0.modified > $1.modified }
    }

    func newDraft() {
        var n = 1
        var url = folder.appendingPathComponent("Untitled.md")
        while FileManager.default.fileExists(atPath: url.path) { n += 1; url = folder.appendingPathComponent("Untitled \(n).md") }
        let template = """
        ---
        title: Untitled Paper
        author: Your Name
        affiliation: Department of Psychology, Your University
        course: Course Number: Course Name
        instructor: Dr. Instructor Name
        date: \(Date().formatted(date: .long, time: .omitted))
        target: 5000
        deadline: \(Self.isoDate(Calendar.current.date(byAdding: .day, value: 30, to: Date())!))
        ---

        # Untitled Paper

        Start writing here. Press the Cite button or Shift-Command-K to add a citation from your library.

        """
        try? template.write(to: url, atomically: true, encoding: .utf8)
        refresh(); selected = url
    }

    static func isoDate(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: d)
    }

    func delete(_ url: URL) {
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        if selected == url { selected = nil }
        refresh()
    }

    // MARK: undo, redo, save

    /// One undo step per burst of typing: a new step starts after a pause of a second. Works the same in both editors.
    private func record(_ old: String) {
        guard old != text else { return }
        if undoStack.isEmpty || Date().timeIntervalSince(lastChange) > 1 {
            undoStack.append(old)
            if undoStack.count > 300 { undoStack.removeFirst() }
        }
        lastChange = Date()
        redoStack = []
        canUndo = true; canRedo = false
    }

    private func restore(_ s: String) {
        restoring = true; text = s; restoring = false
        lastChange = .distantPast
        canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty
    }

    func undo() { guard let s = undoStack.popLast() else { return }; redoStack.append(text); restore(s) }
    func redo() { guard let s = redoStack.popLast() else { return }; undoStack.append(text); restore(s) }

    /// Writes the file now and makes this version the one Revert returns to.
    func save() { saveWork?.cancel(); saveNow(); checkpoint = text }

    /// Back to the last Save (or to the draft as opened). Undo brings the discarded text back.
    func revert() { guard dirty else { return }; lastChange = .distantPast; text = checkpoint }

    private func load() {
        loading = true
        text = selected.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        loading = false
        checkpoint = text; undoStack = []; redoStack = []; canUndo = false; canRedo = false; lastChange = .distantPast
        pdf = nil
        renderNow()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    func saveNow() {
        guard let url = selected else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
        savedAt = Date()
        if let i = items.firstIndex(where: { $0.url == url }) {
            items[i].title = Manuscript.parse(text).meta["title"] ?? items[i].title
            items[i].modified = Date()
        }
    }

    private func scheduleRender() {
        renderWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.renderNow() }
        renderWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func renderNow() {
        guard selected != nil else { pdf = nil; return }
        let out = Manuscript.renderPDF(text, refs: Library.shared.refs)
        pdf = out.data; problems = out.problems
    }

    /// Adds text to a chosen draft, wherever the editor is: at the cursor in the open draft when its editor is showing,
    /// else at the end of that draft's file. Returns the draft's name.
    @discardableResult
    func add(_ s: String, to url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        if url == selected {
            if insertAtCursor != nil { insert(s) } else { text += (text.hasSuffix("\n") ? "\n" : "\n\n") + s.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"; saveNow() }
        } else if let old = try? String(contentsOf: url, encoding: .utf8) {
            let add = (old.hasSuffix("\n") ? "\n" : "\n\n") + s.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
            try? (old + add).write(to: url, atomically: true, encoding: .utf8)
            refresh()
        }
        return name
    }

    func insert(_ s: String) {
        if let f = insertAtCursor { f(s) } else { text += s }
    }

    /// Insert menu, paper details: adds the field to the top of the draft if it is missing, then selects its value.
    func insertField(_ key: String, _ placeholder: String) {
        if !Manuscript.split(text).pairs.contains(where: { $0.key.lowercased() == key }) {
            text = Manuscript.setMeta(text, key, placeholder)
        }
        let re = try! NSRegularExpression(pattern: "^\\s*\(key):[ \\t]*(.*)$", options: [.caseInsensitive, .anchorsMatchLines])
        guard let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return }
        let r = m.range(at: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.selectInEditor?(r) }
    }

    /// Insert menu, structure and text: wraps the selection, or inserts sample text and selects it.
    func insertMarkup(_ before: String, _ after: String, _ sample: String) {
        if let f = wrapSelection { f(before, after, sample) } else { text += before + sample + after }
    }

    var wordCount: Int {
        let body = Manuscript.parse(text).body
        return body.split(whereSeparator: { $0.isWhitespace }).filter { !$0.hasPrefix("#") && !$0.hasPrefix("[@") }.count
    }

    /// Word goal and due date from the front matter: `target: 6000`, `deadline: 2027-01-15`.
    var target: Int? { Manuscript.parse(text).meta["target"].flatMap { Int($0.filter(\.isNumber)) } }
    var deadline: Date? {
        guard let d = Manuscript.parse(text).meta["deadline"] else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: d)
    }
    var daysLeft: Int? {
        deadline.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day ?? 0 }
    }

    func check() {
        checking = true
        let text = self.text, refs = Library.shared.refs, docs = Library.shared.docs, path = Library.shared.indexPath
        DispatchQueue.global(qos: .userInitiated).async {
            let store = try? Store(path: path)
            let items = Checker.run(text: text, refs: refs) { key in
                guard let d = docs.first(where: { $0.citekey == key && !$0.isNote }) else { return nil }
                return try? store?.passages(docID: d.id)
            }
            DispatchQueue.main.async { self.checkItems = items; self.checking = false }
        }
    }

    /// Every place `anchor` is in `text`. A citation key (@smith2020) matches only the whole key, not the start of a longer one.
    static func occurrences(of anchor: String, in text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        guard !anchor.isEmpty else { return out }
        let wholeKey = anchor.hasPrefix("@") && (anchor.last.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false)
        var from = 0
        while from < ns.length {
            let r = ns.range(of: anchor, options: .literal, range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound { break }
            from = r.location + max(r.length, 1)
            if wholeKey, NSMaxRange(r) < ns.length, let c = Unicode.Scalar(ns.character(at: NSMaxRange(r))),
               CharacterSet.alphanumerics.contains(c) || c == "_" || c == ":" { continue }
            out.append(r)
        }
        return out
    }

    /// Check panel: takes the writer to the place a finding is about. Clicking the same finding again goes to the next place it occurs.
    func reveal(_ anchor: String) {
        if mode == "visual" { revealBlock?(anchor); return }
        let found = Drafts.occurrences(of: anchor, in: text)
        guard !found.isEmpty else { return }
        var i = 0
        if let l = revealLast, l.anchor == anchor, let n = found.firstIndex(where: { $0.location > l.from }) { i = n }
        revealLast = (anchor, found[i].location)
        let r = found[i]
        // the popover is still closing; give the editor a moment to take the focus back
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { self.selectInEditor?(r) }
    }

    /// The same paper as a Word document (Office Open XML written by macOS). Page numbers are not included.
    static func docx(_ text: String, refs: [String: RefMeta]) -> Data? {
        let (attr, _) = Manuscript.attributed(text, refs: refs)
        let m = NSMutableAttributedString(attributedString: attr)
        m.mutableString.replaceOccurrences(of: "\u{0C}", with: "\n", options: [], range: NSRange(location: 0, length: m.length))
        return try? m.data(from: NSRange(location: 0, length: m.length),
                           documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }

    func exportWord() {
        guard let url = selected, let data = Drafts.docx(text, refs: Library.shared.refs) else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.init(filenameExtension: "docx")!]
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".docx"
        NSApp.activate()
        if p.runModal() == .OK, let dest = p.url { try? data.write(to: dest); NSWorkspace.shared.activateFileViewerSelecting([dest]) }
    }

    func exportPDF() {
        renderNow()
        guard let data = pdf, let url = selected else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".pdf"
        NSApp.activate()
        if p.runModal() == .OK, let dest = p.url { try? data.write(to: dest); NSWorkspace.shared.activateFileViewerSelecting([dest]) }
    }

    /// Markdown text for a passage: short quotes inline, 40 words or more as a block quote (APA 7, 8.27).
    static func quoteMarkdown(_ h: Hit) -> String {
        let cite = "[@\(h.citekey)" + (h.pageLabel.map { ", p. \($0)" } ?? "") + "]"
        let t = h.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Extract.wordCount(t) >= 40 { return "\n\n> \(t) \(cite)\n\n" }
        var body = t; var end = "."
        if let last = body.last, ".!?".contains(last) { end = last == "." ? "." : String(last); body.removeLast() }
        return end == "." ? "\u{201C}\(body)\u{201D} \(cite)." : "\u{201C}\(body)\(end)\u{201D} \(cite)."
    }

    static func citeMarkdown(_ h: Hit) -> String { "[@\(h.citekey)" + (h.pageLabel.map { ", p. \($0)" } ?? "") + "]" }
}

// MARK: - Views

struct DraftList: View {
    @ObservedObject var drafts: Drafts

    var body: some View {
        List(selection: $drafts.selected) {
            ForEach(drafts.items) { d in
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title).lineLimit(1)
                    Text(d.modified.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
                .tag(d.url)
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.url]) }
                    Button("Move to Trash", role: .destructive) { drafts.delete(d.url) }
                }
            }
        }
        .overlay {
            if drafts.items.isEmpty {
                ContentUnavailableView {
                    Label("No drafts yet", systemImage: "square.and.pencil")
                } description: {
                    Text("Write a paper here with citations from your library, then export an APA formatted PDF.")
                } actions: {
                    Button("New Draft") { drafts.newDraft() }
                    Button("Import a Paper\u{2026}") { drafts.importDocument() }
                }
            }
        }
        .toolbar {
            ToolbarItem { Button { drafts.newDraft() } label: { Label("New Draft", systemImage: "square.and.pencil") }.help("New draft (Markdown file)") }
            ToolbarItem {
                Button { drafts.importDocument() } label: { Label("Import", systemImage: "square.and.arrow.down.on.square") }
                    .help("Import a paper started elsewhere: Word, RTF, OpenDocument, Markdown or text. Your file is not changed.")
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { drafts.importFiles([url]) } }
                }
            }
            return true
        }
        .navigationTitle("Drafts")
        .onAppear { drafts.refresh() }
    }
}

struct DraftEditor: View {
    @ObservedObject var drafts: Drafts
    @ObservedObject var lib: Library
    @StateObject var showCite = Box(false)
    @StateObject private var showPreview = Box(true)
    @StateObject private var showCheck = Box(false)

    var body: some View {
        VStack(spacing: 0) {
            // full labels when there is room, icons only in a narrow window
            ViewThatFits(in: .horizontal) {
                toolbar(.titleAndIcon)
                toolbar(.iconOnly)
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            HSplitView {
                if drafts.mode == "visual" {
                    VisualDraftEditor(drafts: drafts).frame(minWidth: 440)
                } else {
                    MarkdownEditor(drafts: drafts).frame(minWidth: 320)
                }
                if showPreview.value {
                    PDFDataView(data: drafts.pdf).frame(minWidth: 300)
                }
            }
            Divider()
            HStack(spacing: 10) {
                if !drafts.problems.isEmpty {
                    Label("Unknown: \(drafts.problems.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).lineLimit(1).help("These citation keys are not in your library")
                }
                Spacer()
                GoalView(drafts: drafts)
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
    }

    func toolbar<S: LabelStyle>(_ style: S) -> some View {
        HStack(spacing: 10) {
            Picker("Editor", selection: $drafts.mode) {
                Label("Text", systemImage: "text.alignleft").tag("text")
                Label("Visual", systemImage: "rectangle.grid.1x2").tag("visual")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Text: plain Markdown with an Insert menu. Visual: a form for the paper details and blocks you can drag.")
            HStack(spacing: 2) {
                Button { drafts.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!drafts.canUndo).help("Undo the last change")
                    .accessibilityLabel("Undo")
                Button { drafts.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!drafts.canRedo).help("Redo")
                    .accessibilityLabel("Redo")
            }
            Menu {
                Button("Revert to Last Save") { drafts.revert() }.disabled(!drafts.dirty)
            } label: {
                Label(drafts.dirty ? "Save" : "Saved", systemImage: drafts.dirty ? "square.and.arrow.down" : "checkmark.circle")
            } primaryAction: { drafts.save() }
            .fixedSize()
            .help(drafts.dirty ? "Save this version (Command-S). Your typing is also kept automatically, so nothing is lost if the app closes."
                               : "Saved. The arrow lets you go back to this version later.")
            .background { Button("") { drafts.save() }.keyboardShortcut("s", modifiers: .command).hidden() }
            if drafts.mode == "text" { insertMenu }
            Button { showCite.value = true } label: { Label("Cite", systemImage: "quote.bubble") }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .help("Find a passage and insert its citation (Shift-Command-K)")
                .popover(isPresented: $showCite.value, arrowEdge: .bottom) { CitePicker(lib: lib, drafts: drafts) { showCite.value = false } }
            Button { drafts.check(); showCheck.value = true } label: { Label("Check", systemImage: "checklist") }
                .help("Check citations, references and quotes before handing in")
                .popover(isPresented: $showCheck.value, arrowEdge: .bottom) {
                    if drafts.checking { ProgressView().padding(40) } else {
                        CheckPanel(items: drafts.checkItems) { item in
                            showCheck.value = false
                            if let a = item.anchor { drafts.reveal(a) }
                        }
                    }
                }
            Button { drafts.importDocument() } label: { Label("Import", systemImage: "square.and.arrow.down.on.square") }
                .help("Import a paper started elsewhere as a new draft: Word, RTF, OpenDocument, Markdown or text. It is formatted for you.")
            Menu {
                Button("PDF (APA 7)…") { drafts.exportPDF() }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Word Document…") { drafts.exportWord() }
                Button("LaTeX for Overleaf (.zip)…") {
                    drafts.save()
                    if let u = drafts.selected { BibExport.exportDraft(text: drafts.text, name: u.deletingPathExtension().lastPathComponent, refs: Library.shared.refs) }
                }
            } label: { Label("Export", systemImage: "arrow.down.doc") }
            .fixedSize()
            Toggle(isOn: $showPreview.value) { Label("Preview", systemImage: "doc.richtext") }.toggleStyle(.button)
        }
        .labelStyle(style)
    }
}

extension DraftEditor {
    /// Everything a paper is made of, so nobody has to remember the Markdown for it.
    var insertMenu: some View {
        Menu {
            Section("Paper details") {
                Button("Title") { drafts.insertField("title", "Title of the Paper") }
                Button("Author") { drafts.insertField("author", "Your Name") }
                Button("Affiliation") { drafts.insertField("affiliation", "Department, University") }
                Button("Course") { drafts.insertField("course", "Course Number: Course Name") }
                Button("Instructor") { drafts.insertField("instructor", "Dr. Instructor Name") }
                Button("Date") { drafts.insertField("date", Date().formatted(date: .long, time: .omitted)) }
                Button("Word Goal") { drafts.insertField("target", "2500") }
                Button("Deadline") {
                    drafts.insertField("deadline", Drafts.isoDate(Calendar.current.date(byAdding: .day, value: 14, to: Date())!))
                }
            }
            Section("Structure") {
                Button("Heading") { drafts.insertMarkup("\n\n# ", "\n\n", "Heading") }
                Button("Subheading") { drafts.insertMarkup("\n\n## ", "\n\n", "Subheading") }
                Button("Small Heading") { drafts.insertMarkup("\n\n### ", "\n\n", "Small heading") }
                Button("Block Quote") { drafts.insertMarkup("\n\n> ", "\n\n", "Quoted text") }
                Button("Bulleted List") { drafts.insertMarkup("\n\n- ", "\n- Second item\n\n", "First item") }
                Button("Numbered List") { drafts.insertMarkup("\n\n1. ", "\n2. Second item\n\n", "First item") }
                Button("Page Break") { drafts.insert("\n\n\\newpage\n\n") }
            }
            Section("Text") {
                Button("Bold") { drafts.insertMarkup("**", "**", "bold text") }.keyboardShortcut("b")
                Button("Italic") { drafts.insertMarkup("*", "*", "italic text") }.keyboardShortcut("i")
            }
            Section {
                Button("Citation from Your Library…") { showCite.value = true }
            }
        } label: { Label("Insert", systemImage: "plus.square") }
        .fixedSize()
        .help("Insert paper details, headings, lists, quotes and citations")
    }
}

/// Search inside a popover; picking a result inserts the citation or the quote with its citation.
struct CitePicker: View {
    @ObservedObject var lib: Library
    @ObservedObject var drafts: Drafts
    var done: () -> Void
    @StateObject private var query = Box("")
    @StateObject private var hits = Box<[Hit]>([])

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Describe the passage you want to cite", text: $query.value)
                .textFieldStyle(.roundedBorder)
                .onChange(of: query.value) { _, q in
                    lib.search(q, limit: 8) { r in if q == query.value { hits.value = r.filter { !lib.isNote($0) } } }
                }
            if hits.value.isEmpty {
                Text(query.value.count < 3 ? "Type a few words." : "No passages found.").foregroundStyle(.secondary).font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(hits.value, id: \.chunkID) { h in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(h.text).lineLimit(3).font(.callout)
                            HStack {
                                Text(lib.citation(h)).font(.caption.monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                Button("Cite") { drafts.insert(Drafts.citeMarkdown(h)); done() }
                                Button("Quote") { drafts.insert(Drafts.quoteMarkdown(h)); done() }
                            }
                            .controlSize(.small)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4)))
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 460, height: 380)
    }
}

/// Plain NSTextView: undo, spelling, find, and insertion at the cursor.
struct MarkdownEditor: NSViewRepresentable {
    @ObservedObject var drafts: Drafts
    @ObservedObject var look = Appearance.shared

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        weak var view: NSTextView?
        init(_ p: MarkdownEditor) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let v = view else { return }
            parent.drafts.text = v.string
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let v = scroll.documentView as! NSTextView
        v.delegate = context.coordinator
        v.font = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        v.isRichText = false
        v.allowsUndo = true
        v.isContinuousSpellCheckingEnabled = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.usesFindBar = true
        v.textContainerInset = NSSize(width: 18, height: 16)
        let p = NSMutableParagraphStyle(); p.lineSpacing = 4
        v.defaultParagraphStyle = p
        v.string = drafts.text
        context.coordinator.view = v
        let d = drafts
        d.revealBlock = nil
        drafts.insertAtCursor = { [weak v] s in
            guard let v else { d.text += s; return }
            v.window?.makeFirstResponder(v)
            v.insertText(s, replacementRange: v.selectedRange())
        }
        drafts.selectInEditor = { [weak v] r in
            guard let v, NSMaxRange(r) <= (v.string as NSString).length else { return }
            v.window?.makeFirstResponder(v)
            v.setSelectedRange(r); v.scrollRangeToVisible(r)
            v.showFindIndicator(for: r)
        }
        drafts.wrapSelection = { [weak v] before, after, sample in
            guard let v else { d.text += before + sample + after; return }
            v.window?.makeFirstResponder(v)
            let r = v.selectedRange()
            let sel = (v.string as NSString).substring(with: r)
            let inner = sel.isEmpty ? sample : sel
            v.insertText(before + inner + after, replacementRange: r)
            v.setSelectedRange(NSRange(location: r.location + (before as NSString).length, length: (inner as NSString).length))
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let v = scroll.documentView as? NSTextView else { return }
        // reading surface and text size from Settings > Appearance
        let look = Appearance.shared
        let colors = look.effectiveSurface.colors?.ns
        v.backgroundColor = colors?.0 ?? .textBackgroundColor
        v.textColor = colors?.1 ?? .labelColor
        v.insertionPointColor = colors?.1 ?? .labelColor
        scroll.backgroundColor = v.backgroundColor
        let size = CGFloat(13.5 * look.scale)
        if v.font?.pointSize != size { v.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular) }
        let p = NSMutableParagraphStyle(); p.lineSpacing = look.leading
        v.defaultParagraphStyle = p
        v.typingAttributes[.paragraphStyle] = p
        if v.string != drafts.text { v.string = drafts.text; v.undoManager?.removeAllActions() }
    }
}

struct PDFDataView: NSViewRepresentable {
    var data: Data?
    final class Coordinator { var last: Data? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .underPageBackgroundColor
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        guard data != context.coordinator.last else { return }
        context.coordinator.last = data
        let page = v.currentPage.flatMap { v.document?.index(for: $0) } ?? 0
        v.document = data.flatMap { PDFDocument(data: $0) }
        if let doc = v.document, page < doc.pageCount, let p = doc.page(at: page) { v.go(to: p) }
    }
}

/// Words written against the goal, and days to the deadline, from the draft's front matter.
struct GoalView: View {
    @ObservedObject var drafts: Drafts
    var body: some View {
        HStack(spacing: 8) {
            if let t = drafts.target, t > 0 {
                ProgressView(value: Double(min(drafts.wordCount, t)), total: Double(t)).frame(width: 70)
                Text("\(drafts.wordCount.formatted()) / \(t.formatted()) words").monospacedDigit()
            } else {
                Text("\(drafts.wordCount.formatted()) words").monospacedDigit()
            }
            if let d = drafts.daysLeft {
                Text(d > 1 ? "\(d) days left" : d == 1 ? "due tomorrow" : d == 0 ? "due today" : "\(-d) days late")
                    .foregroundStyle(d < 0 ? .red : d <= 3 ? .orange : .secondary)
            }
        }
        .foregroundStyle(.secondary)
        .help("Word goal and deadline: Insert menu in the text editor, or Paper details in the visual editor")
    }
}
