import Foundation
import Combine
import CoreGraphics

/// Drafts on the iPad: Markdown files in Drafts in the app's documents (Files, On My iPad, Passage, Drafts), the same
/// format as on the Mac (spec/drafts.md). The text is saved a moment after typing stops; the APA preview follows it.
@MainActor
final class MobileDrafts: ObservableObject {
    @Published private(set) var items: [DraftText.Item] = []
    @Published var selected: URL? { didSet { if selected != oldValue { load() } } }
    @Published var text = "" { didSet { if !loading && text != oldValue { scheduleSave(); scheduleRender() } } }
    @Published private(set) var pdf: Data?
    /// The preview's pages as images, made only while the preview is open. A PDFKit view was tried first: setting a
    /// new document into it while it was on screen sent UIKit into an endless first responder loop (simulator, 7.12.2026).
    @Published private(set) var pages: [CGImage] = []
    var previewOpen = false { didSet { if previewOpen && !oldValue { renderNow(); makePages() } } }
    @Published private(set) var problems: [String] = []
    @Published private(set) var checkItems: [CheckItem] = []
    @Published private(set) var checking = false
    @Published private(set) var savedAt: Date?

    let folder: URL
    /// Set by the library: reference data for citations, and the check with the passages of the index.
    var references: @MainActor () -> [String: RefMeta] = { [:] }
    var runCheck: @MainActor (String, [String: RefMeta]) async -> [CheckItem] = { _, _ in [] }
    /// Set by the open editor.
    var insertAtCursor: ((String) -> Void)?
    var selectInEditor: ((NSRange) -> Void)?
    var wrapSelection: ((String, String, String) -> Void)?

    private var refsCache: [String: RefMeta]?
    /// The text the preview was made from; a render of the same text is skipped.
    private var renderedText: String?
    private var loading = false
    private var saveWork: DispatchWorkItem?
    private var renderWork: DispatchWorkItem?
    private var revealLast: (anchor: String, from: Int)?

    init(folder: URL? = nil) {
        let d = folder
            ?? ProcessInfo.processInfo.environment["PASSAGE_DRAFTS_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }   // used for testing
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Drafts")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        self.folder = d
        refresh()
    }

    var refs: [String: RefMeta] {
        if let r = refsCache { return r }
        let r = references(); refsCache = r; return r
    }

    /// The library changed (update, new .bib file): citations are resolved again.
    func libraryChanged() { refsCache = nil; if selected != nil { renderNow(force: true) } }

    func refresh() { items = DraftText.list(in: folder) }

    func newDraft() {
        guard let url = DraftText.create(in: folder, hint: "Start writing here. Tap Cite to add a citation from your library.") else { return }
        refresh(); selected = url
    }

    /// Deletes the file. The view asks first: the app's own documents have no Recently Deleted.
    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        if selected == url { selected = nil }
        refresh()
    }

    /// The sample library's drafts with today's dates; a draft of the student's own with the same name stays.
    func seedSample(from dir: URL) {
        var added = UserDefaults.standard.stringArray(forKey: "mobile.sampleDraftsAdded") ?? []
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "md" {
            let target = folder.appendingPathComponent(f.lastPathComponent)
            guard !FileManager.default.fileExists(atPath: target.path),
                  let t = try? String(contentsOf: f, encoding: .utf8),
                  (try? DraftText.fillSample(t).write(to: target, atomically: true, encoding: .utf8)) != nil else { continue }
            if !added.contains(f.lastPathComponent) { added.append(f.lastPathComponent) }
        }
        UserDefaults.standard.set(added, forKey: "mobile.sampleDraftsAdded")
        refresh()
    }

    // MARK: editing

    private func load() {
        saveWork?.cancel(); renderWork?.cancel()
        loading = true
        text = selected.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        loading = false
        checkItems = []; revealLast = nil
        pdf = nil
        renderNow(force: true)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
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

    func renderNow(force: Bool = false) {
        renderWork?.cancel()
        guard selected != nil else { pdf = nil; problems = []; pages = []; renderedText = nil; return }
        guard force || pdf == nil || renderedText != text else { return }
        let out = Manuscript.renderPDF(text, refs: refs)
        pdf = out.data; problems = out.problems; renderedText = text
        if previewOpen { makePages() }
    }

    private func makePages() { pages = pdf.map { Self.pageImages($0) } ?? [] }

    /// Every page of a PDF drawn on white, at twice its size for a sharp preview.
    nonisolated static func pageImages(_ data: Data, scale: CGFloat = 2) -> [CGImage] {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider), doc.numberOfPages > 0 else { return [] }
        return (1...doc.numberOfPages).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            let w = Int(box.width * scale), h = Int(box.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.drawPDFPage(page)
            return ctx.makeImage()
        }
    }

    func insert(_ s: String) {
        if let f = insertAtCursor { f(s) } else { text += s }
    }

    /// Paper details: adds the field to the front matter when it is missing, then selects its value.
    func insertField(_ key: String, _ placeholder: String) {
        if Manuscript.parse(text).meta[key] == nil {
            if text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
                text.insert(contentsOf: "\n\(key): \(placeholder)", at: end.lowerBound)
            } else {
                text = "---\n\(key): \(placeholder)\n---\n\n" + text
            }
        }
        let re = try! NSRegularExpression(pattern: "^\\s*\(key):[ \\t]*(.*)$", options: [.caseInsensitive, .anchorsMatchLines])
        guard let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return }
        let r = m.range(at: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.selectInEditor?(r) }
    }

    /// Structure and text: wraps the selection, or inserts sample text and selects it.
    func insertMarkup(_ before: String, _ after: String, _ sample: String) {
        if let f = wrapSelection { f(before, after, sample) } else { text += before + sample + after }
    }

    var wordCount: Int { DraftText.wordCount(text) }
    var target: Int? { DraftText.target(text) }
    var daysLeft: Int? { DraftText.daysLeft(DraftText.deadline(text)) }

    // MARK: check and export

    func check() {
        saveNow()
        checking = true
        refsCache = nil
        let t = text, r = refs
        Task {
            let items = await runCheck(t, r)
            checkItems = items; checking = false
        }
    }

    /// Takes the writer to the place a finding is about; the same finding again goes to the next place.
    func reveal(_ anchor: String) {
        let found = DraftText.occurrences(of: anchor, in: text)
        guard !found.isEmpty else { return }
        var i = 0
        if let l = revealLast, l.anchor == anchor, let n = found.firstIndex(where: { $0.location > l.from }) { i = n }
        revealLast = (anchor, found[i].location)
        let r = found[i]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.selectInEditor?(r) }
    }

    private var name: String { selected?.deletingPathExtension().lastPathComponent ?? "Draft" }

    private func exportDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// The paper as an APA 7 PDF in a temporary file, for the share sheet.
    func exportPDF() -> URL? {
        saveNow(); renderNow()
        guard let data = pdf else { return nil }
        let url = exportDir().appendingPathComponent(name + ".pdf")
        return (try? data.write(to: url)) != nil ? url : nil
    }

    /// The paper as a Word document, written by Passage (iPadOS has no Word writer): the same text and
    /// layout as the PDF, with the page number in the header.
    func exportWord() -> URL? {
        saveNow()
        let url = exportDir().appendingPathComponent(name + ".docx")
        return (try? WordWriter.docx(text, refs: refs).data.write(to: url)) != nil ? url : nil
    }

    /// main.tex and references.bib in a zip, for Overleaf (Latex.writeProject, as on the Mac).
    func exportLaTeX() -> URL? {
        saveNow()
        let fm = FileManager.default
        let dir = exportDir().appendingPathComponent(name + " (LaTeX)", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = exportDir().appendingPathComponent(name + " (LaTeX).zip")
        do { _ = try Latex.writeProject(text, refs: refs, to: dir); try Latex.zip(dir, to: zip) } catch { return nil }
        return zip
    }

    /// The Markdown file itself, saved first.
    func exportMarkdown() -> URL? { saveNow(); return selected }
}
