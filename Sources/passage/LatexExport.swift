import AppKit
import Combine

/// The draft as a zip for Overleaf, the library as a .bib file, and a .bib file kept up to date.
final class BibExport: ObservableObject {
    static let shared = BibExport()

    /// a .bib file Passage rewrites whenever the reference data changes
    @Published var livePath: String?
    @Published var status = ""
    private var bag = Set<AnyCancellable>()

    private init() {
        livePath = Access.restore("bibExport")?.path ?? UserDefaults.standard.string(forKey: "bibExport")
    }

    func start(lib: Library) {
        lib.$refs.dropFirst().debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] refs in self?.writeLive(refs) }.store(in: &bag)
    }

    /// A .bib file Passage also reads would feed its own output back in, so those are refused.
    private func isSource(_ url: URL, lib: Library) -> Bool {
        let p = url.standardizedFileURL.path
        if let b = lib.bibFile, URL(fileURLWithPath: b).standardizedFileURL.path == p { return true }
        if let f = lib.pdfFolder, url.deletingLastPathComponent().standardizedFileURL.path == URL(fileURLWithPath: f).standardizedFileURL.path { return true }
        return false
    }

    private func askForFile(_ name: String, lib: Library) -> URL? {
        let p = NSSavePanel()
        p.allowedContentTypes = [.init(filenameExtension: "bib")!]
        p.nameFieldStringValue = name
        p.message = "Where should Passage save the BibTeX file?"
        NSApp.activate()
        guard p.runModal() == .OK, let url = p.url else { return nil }
        if isSource(url, lib: lib) {
            Self.alert("Passage reads this .bib file", "It is your BibTeX file or in your PDF folder, so Passage would read its own export back in. Choose another place, for example your LaTeX project folder.")
            return nil
        }
        return url
    }

    func exportOnce(lib: Library) {
        guard let url = askForFile("Passage library.bib", lib: lib) else { return }
        do {
            try Latex.bibFile(lib.refs).write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { Self.alert("The .bib file could not be written", error.localizedDescription) }
    }

    func chooseLive(lib: Library) {
        guard let url = askForFile("references.bib", lib: lib) else { return }
        // the save panel gives access to this file; a bookmark keeps it after a restart (App Store build)
        if !FileManager.default.fileExists(atPath: url.path) { try? Data().write(to: url) }
        Access.remember(url, key: "bibExport")
        UserDefaults.standard.set(url.path, forKey: "bibExport")
        livePath = url.path
        writeLive(lib.refs, force: true)
    }

    func stopLive() {
        Access.forget("bibExport")
        UserDefaults.standard.removeObject(forKey: "bibExport")
        livePath = nil; status = ""
    }

    private func writeLive(_ refs: [String: RefMeta], force: Bool = false) {
        guard let path = livePath else { return }
        let url = URL(fileURLWithPath: path)
        let text = Latex.bibFile(refs)
        if !force, (try? String(contentsOf: url, encoding: .utf8)) == text { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            status = "Written \(Date().formatted(date: .omitted, time: .shortened)), \(refs.values.filter { $0.source != "index" }.count) entries"
        } catch { status = "Could not write: \(error.localizedDescription)" }
    }

    // MARK: the draft for Overleaf

    static func exportDraft(text: String, name: String, refs: [String: RefMeta]) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.zip]
        p.nameFieldStringValue = name + " (LaTeX).zip"
        p.message = "A zip with main.tex and references.bib, for Overleaf or any LaTeX editor"
        NSApp.activate()
        guard p.runModal() == .OK, let dest = p.url else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }
        do {
            let r = try Latex.writeProject(text, refs: refs, to: tmp)
            try Latex.zip(tmp, to: dest)
            var info = "In Overleaf choose New Project, Upload Project and pick this zip; it compiles as it is. In a LaTeX editor on your Mac, unzip it and compile main.tex with Biber."
            if !r.missing.isEmpty { info += "\n\nNot in your library, so not in references.bib: " + r.missing.joined(separator: ", ") + "." }
            if !r.partial.isEmpty { info += "\n\nOnly name and year known, so left out of references.bib: " + r.partial.joined(separator: ", ") + ". Find Online on the paper can fill them in." }
            let a = NSAlert(); a.messageText = "LaTeX project saved"; a.informativeText = info
            a.addButton(withTitle: "Show in Finder"); a.addButton(withTitle: "Open Overleaf"); a.addButton(withTitle: "Done")
            switch a.runModal() {
            case .alertFirstButtonReturn: NSWorkspace.shared.activateFileViewerSelecting([dest])
            case .alertSecondButtonReturn: NSWorkspace.shared.open(URL(string: "https://www.overleaf.com/project")!)
            default: break
            }
        } catch { alert("The LaTeX project could not be saved", error.localizedDescription) }
    }

    static func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        NSApp.activate(); a.runModal()
    }
}
