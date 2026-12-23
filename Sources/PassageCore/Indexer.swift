import Foundation

struct IndexStats {
    var new = 0, skipped = 0, failed = 0, chunks = 0, removed = 0
    var seconds = 0.0
    var summary: String {
        String(format: "%d indexed (%d passages), %d unchanged, %d unreadable, %d removed in %.1f s",
               new, chunks, skipped, failed, removed, seconds)
    }
}

/// Indexes a PDF folder, a Zotero data directory and a Markdown notes folder. Unchanged files are skipped.
/// Used by the CLI and the menu bar app.
enum Indexer {
    private struct Entry: Decodable { var file: String; var title: String?; var authors: [String]?; var year: String?; var citekey: String? }

    private static func mtime(_ url: URL) -> Double {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
    }

    /// Files with one of the extensions; Word's lock files (~$name.docx) are skipped.
    private static func files(in dir: URL, exts: Set<String>) -> [URL] {
        (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles])?
            .compactMap { $0 as? URL }
            .filter { exts.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix("~$") } ?? [])
            .sorted { $0.path < $1.path }
    }

    static func run(store: Store, embedder: Embedder, pdfs: URL?, zotero: URL?, notes: URL?, exclude: [String] = [],
                    log: @escaping (String) -> Void = { _ in },
                    progress: (Int, Int) -> Void = { _, _ in }) throws -> IndexStats {
        let started = Date()
        var stats = IndexStats()

        func fresh(_ path:String, _ stamp:Double, _ url:URL) -> Bool {
            guard store.docMtime(path:path) == stamp else {return false}
            #if os(macOS)
            let previous=store.meta("reader-"+OCRia.id(url))
            if previous == nil && !Extract.useOCRia && !Extract.readTables && !FileManager.default.fileExists(atPath: OCRia.folder(url).path) {return true}
            return previous == OCRia.signature(url)
            #else
            return true
            #endif
        }
        // gather the work first so progress has a total
        var jobs: [(meta: DocMeta, load: () -> [Chunk]?)] = []
        var keep: [String: Set<String>] = ["folder": [], "zotero": [], "notes": []]

        if let dir = pdfs {
            var sidecar: [String: Entry] = [:]
            if let d = try? Data(contentsOf: dir.appendingPathComponent("library.json")),
               let entries = try? JSONDecoder().decode([Entry].self, from: d) {
                for e in entries { sidecar[e.file] = e }
            }
            let list = files(in: dir, exts: ["pdf"])
            log("PDF folder: \(list.count) files")
            for url in list where !Exclusions.isExcluded(url.path, folders: exclude) {
                keep["folder"]!.insert(url.path)
                let m = mtime(url)
                if fresh(url.path,m,url) { stats.skipped += 1; continue }
                let e = sidecar[url.lastPathComponent]
                // missing title, authors and citekey are filled in after the PDF is read (fillFolderMeta)
                let meta = DocMeta(source: "folder", path: url.path, key: nil,
                                   title: e?.title ?? url.deletingPathExtension().lastPathComponent,
                                   authors: e?.authors ?? [], year: e?.year, citekey: e?.citekey ?? "", mtime: m)
                jobs.append((meta, {
                    guard let r = Extract.pdf(at: url) else { return nil }
                    if r.ocrPages > 0 { log("  text recognised on \(r.ocrPages) scanned pages of \(url.lastPathComponent)") }
                    return r.chunks
                }))
            }
        }

        if let dir = zotero {
            let items = try Zotero.read(dataDir: dir)
            log("Zotero: \(items.count) PDF attachments")
            for it in items where !Exclusions.isExcluded(it.pdfURL.path, folders: exclude) {
                keep["zotero"]!.insert(it.meta.path)
                if fresh(it.meta.path,it.meta.mtime,it.pdfURL) { stats.skipped += 1; continue }
                // annotations live in Zotero's database, so the PDF's own annotations are not read twice
                jobs.append((it.meta, {
                    guard let r = Extract.pdf(at: it.pdfURL, includeFileAnnotations: false) else { return nil }
                    if r.ocrPages > 0 { log("  text recognised on \(r.ocrPages) scanned pages of \(it.pdfURL.lastPathComponent)") }
                    return r.chunks + it.annotations
                }))
            }
        }

        if let dir = notes {
            let list = files(in: dir, exts: Extract.noteExtensions)
            log("Notes: \(list.count) files (Word, RTF, Markdown, text)")
            for url in list where !Exclusions.isExcluded(url.path, folders: exclude) {
                keep["notes"]!.insert(url.path)
                let m = mtime(url)
                if store.docMtime(path: url.path) == m { stats.skipped += 1; continue }
                let name = url.deletingPathExtension().lastPathComponent
                jobs.append((DocMeta(source: "notes", path: url.path, key: nil, title: name, authors: [], year: nil,
                                     citekey: "note:" + name, mtime: m), {
                    ["md", "markdown"].contains(url.pathExtension.lowercased()) ? (Extract.markdown(at: url) as [Chunk]?) : Extract.document(at: url)
                }))
            }
        }

        progress(0, jobs.count)
        for (i, job) in jobs.enumerated() {
            var meta = job.meta
            guard let chunks = job.load() else {
                stats.failed += 1; log("  ! cannot read \((meta.path as NSString).lastPathComponent)")
                progress(i + 1, jobs.count); continue
            }
            if meta.source == "folder" { fillFolderMeta(&meta, root: pdfs) }
            if chunks.isEmpty { log("  ! no text in \((meta.path as NSString).lastPathComponent) (check the scan or encryption)") }
            let vecs = embedder.embed(chunks)
            try store.write(doc: meta, chunks: chunks, vectors: vecs)
            #if os(macOS)
            if meta.source == "folder" || meta.source == "zotero" {
                let url=URL(fileURLWithPath:meta.path)
                try store.setMeta("reader-"+OCRia.id(url),OCRia.signature(url))
            }
            #endif
            stats.new += 1; stats.chunks += chunks.count
            log("  + \(meta.citekey)  (\(chunks.count) passages)")
            progress(i + 1, jobs.count)
        }

        if pdfs != nil { stats.removed += try store.prune(source: "folder", keep: keep["folder"]!) }
        if zotero != nil { stats.removed += try store.prune(source: "zotero", keep: keep["zotero"]!) }
        if notes != nil { stats.removed += try store.prune(source: "notes", keep: keep["notes"]!) }
        stats.seconds = Date().timeIntervalSince(started)
        return stats
    }

    /// Completes title, authors and citekey of a folder PDF from library.json or the PDF's own attributes.
    /// library.json is read from the PDF's own folder and then from the top of the PDF folder, so a paper keeps its
    /// citation key when it is moved into a subfolder (Organize with AI does that).
    private static func fillFolderMeta(_ meta: inout DocMeta, root: URL?) {
        let url = URL(fileURLWithPath: meta.path)
        let dir = url.deletingLastPathComponent()
        var entry: Entry?
        for d in [dir, root].compactMap({ $0 }) where entry == nil {
            if let data = try? Data(contentsOf: d.appendingPathComponent("library.json")),
               let entries = try? JSONDecoder().decode([Entry].self, from: data) {
                entry = entries.first { $0.file == url.lastPathComponent }
            }
        }
        if entry?.title == nil || entry?.authors == nil, let r = Extract.pdfAttributes(at: url) {
            if entry?.title == nil, let t = r.title { meta.title = t }
            if entry?.authors == nil, let a = r.author {
                meta.authors = a.components(separatedBy: CharacterSet(charactersIn: ",;")).compactMap {
                    $0.trimmingCharacters(in: .whitespaces).split(separator: " ").last.map(String.init) }
            }
        }
        meta.citekey = entry?.citekey ?? Citation.makeKey(authors: meta.authors, year: meta.year, title: meta.title)
    }
}
