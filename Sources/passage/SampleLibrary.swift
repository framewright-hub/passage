import AppKit
import PDFKit

/// A small fictional library that ships inside the app, so anyone (including an App Store reviewer) can try
/// Passage without their own papers. Every paper says on each page that it is a fictional sample.
enum SampleLibrary {
    static let folderName = "Passage Sample Library"
    static let notice = "Fictional sample for Passage: Find and Cite. Not a real study."

    struct Paper {
        var meta: [String: String]
        var sections: [(String, String)]   // heading, text
        var file: String { (meta["key"] ?? "paper") + ".pdf" }
    }

    static func parsePaper(_ text: String) -> Paper {
        let parsed = Manuscript.parse(text)
        var sections: [(String, String)] = []
        var heading = "", body: [String] = []
        for line in parsed.body.components(separatedBy: .newlines) {
            if line.hasPrefix("# ") {
                if !heading.isEmpty { sections.append((heading, body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
                heading = String(line.dropFirst(2)); body = []
            } else { body.append(line) }
        }
        if !heading.isEmpty { sections.append((heading, body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
        return Paper(meta: parsed.meta, sections: sections)
    }

    static func people(_ s: String) -> [RefMeta.Person] {
        s.components(separatedBy: ";").compactMap { p in
            let parts = p.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let f = parts.first, !f.isEmpty else { return nil }
            return .init(family: f, given: parts.count > 1 ? parts[1] : "")
        }
    }

    /// A journal style article: running head, title, authors, sections, notice and page number on every page.
    static func renderArticle(_ p: Paper) -> Data {
        let serif = NSFont(name: "Times New Roman", size: 12) ?? NSFont(name: "Times", size: 12)!
        func font(_ size: CGFloat, _ traits: NSFontDescriptor.SymbolicTraits = []) -> NSFont {
            let d = serif.fontDescriptor.withSymbolicTraits(traits)
            return NSFont(descriptor: d, size: size) ?? serif
        }
        func para(_ align: NSTextAlignment = .justified, first: CGFloat = 0, after: CGFloat = 6) -> NSParagraphStyle {
            let s = NSMutableParagraphStyle(); s.alignment = align; s.firstLineHeadIndent = first; s.paragraphSpacing = after
            s.lineHeightMultiple = 1.5; s.hyphenationFactor = 0; return s
        }
        let out = NSMutableAttributedString()
        func add(_ t: String, _ f: NSFont, _ s: NSParagraphStyle) {
            out.append(NSAttributedString(string: t + "\n", attributes: [.font: f, .paragraphStyle: s, .foregroundColor: NSColor.black]))
        }
        add(p.meta["title"] ?? "", font(17, .bold), para(.left, after: 8))
        let names = people(p.meta["authors"] ?? "").map { "\($0.given) \($0.family)" }
        add(names.joined(separator: ", "), font(11.5), para(.left, after: 14))
        for (h, text) in p.sections {
            add(h, font(12, .bold), para(.left, after: 4))
            for (i, pg) in text.components(separatedBy: "\n\n").enumerated() where !pg.isEmpty {
                add(pg.replacingOccurrences(of: "\n", with: " "), h == "Abstract" ? font(11.5, .italic) : font(12.5), para(first: i == 0 ? 0 : 18, after: 9))
            }
            out.append(NSAttributedString(string: "\n", attributes: [.font: font(6)]))
        }

        let page = CGSize(width: 612, height: 792), margin: CGFloat = 72
        let storage = NSTextStorage(attributedString: out)
        let layout = NSLayoutManager(); storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = []
        repeat {
            let c = NSTextContainer(size: CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin - 10))
            c.lineFragmentPadding = 0; layout.addTextContainer(c); containers.append(c); layout.ensureLayout(for: c)
        } while NSMaxRange(layout.glyphRange(for: containers.last!)) < layout.numberOfGlyphs && containers.count < 50

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let info: [CFString: Any] = [kCGPDFContextTitle: p.meta["title"] ?? "", kCGPDFContextAuthor: names.joined(separator: ", "),
                                     kCGPDFContextCreator: "Passage sample library"]
        let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary)!
        let small = font(8.5), grey = NSColor(white: 0.35, alpha: 1)
        let head = "\(p.meta["journal"] ?? ""), \(p.meta["year"] ?? "") · \(notice)"
        for (i, c) in containers.enumerated() {
            ctx.beginPDFPage(nil); ctx.saveGState()
            ctx.translateBy(x: 0, y: page.height); ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: c), at: CGPoint(x: margin, y: margin + 10))
            NSAttributedString(string: head, attributes: [.font: small, .foregroundColor: grey]).draw(at: CGPoint(x: margin, y: margin - 30))
            let n = NSAttributedString(string: "\(i + 1)", attributes: [.font: font(10), .foregroundColor: NSColor.black])
            n.draw(at: CGPoint(x: page.width - margin - n.size().width, y: page.height - margin + 30))
            NSGraphicsContext.restoreGraphicsState(); ctx.restoreGState(); ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// Turns every page into an image, as from a library scanner, so the text must be recognised by OCR.
    static func scan(_ data: Data) -> Data? {
        guard let src = PDFDocument(data: data) else { return nil }
        let out = PDFDocument()
        for i in 0..<src.pageCount {
            guard let p = src.page(at: i) else { continue }
            let b = p.bounds(for: .mediaBox), s: CGFloat = 150 / 72
            let img = p.thumbnail(of: NSSize(width: b.width * s, height: b.height * s), for: .mediaBox)
            let canvas = NSImage(size: img.size)
            canvas.lockFocus()
            NSColor(white: 0.94, alpha: 1).setFill(); NSRect(origin: .zero, size: img.size).fill()
            let t = NSAffineTransform(); t.translateX(by: img.size.width / 2, yBy: img.size.height / 2); t.rotate(byDegrees: 0.6)
            t.translateX(by: -img.size.width / 2, yBy: -img.size.height / 2); t.concat()
            img.draw(in: NSRect(origin: .zero, size: img.size), from: .zero, operation: .multiply, fraction: 1)
            canvas.unlockFocus()
            canvas.size = b.size   // same pixels, page size in points as the original
            if let page = PDFPage(image: canvas) { out.insert(page, at: out.pageCount) }
        }
        return out.dataRepresentation()
    }

    /// passage make-sample sample/source sample/build
    static func build(source: URL, output: URL) throws {
        let fm = FileManager.default
        let root = output.appendingPathComponent(folderName)
        try? fm.removeItem(at: root)
        let papersDir = root.appendingPathComponent("Papers"), notesDir = root.appendingPathComponent("Notes"),
            draftsDir = root.appendingPathComponent("Drafts")
        for d in [papersDir, notesDir, draftsDir] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }

        var bib: [String] = [], sidecar: [[String: Any]] = []
        var placed: [(key: String, index: Int, page: String, text: String)] = []
        let files = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in files where f.pathExtension == "md" && !f.lastPathComponent.contains(" ") {
            let paper = parsePaper(try String(contentsOf: f, encoding: .utf8))
            let m = paper.meta
            var pdf = renderArticle(paper)
            let pages = PDFDocument(data: pdf)?.pageCount ?? 1
            if let h = m["highlight"], let doc = PDFDocument(data: pdf) {
                // several highlights per paper, separated by ||; each is "words | comment"
                let colors: [NSColor] = [.systemYellow, .systemGreen, .systemPink, .systemBlue, .systemOrange]
                for (n, item) in h.components(separatedBy: "||").enumerated() {
                    let parts = item.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard let words = parts.first, !words.isEmpty else { continue }
                    // PDFKit's findString does not match across line breaks, so look the words up in the page text
                    let pattern = words.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
                    var pageIndex = -1
                    let found: (PDFPage, PDFSelection)? = (0..<doc.pageCount).lazy.compactMap { i -> (PDFPage, PDFSelection)? in
                        guard let pg = doc.page(at: i), let t = pg.string,
                              let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                              let sel = pg.selection(for: NSRange(r, in: t)) else { return nil }
                        pageIndex = i
                        return (pg, sel)
                    }.first
                    guard let (pg, sel) = found else { print("warning: highlight not found in \(paper.file): \(words)"); continue }
                    // one highlight over several lines, as Preview makes it: union bounds plus one quad per line
                    let lines = sel.selectionsByLine().map { $0.bounds(for: pg) }
                    let all = lines.dropFirst().reduce(lines[0]) { $0.union($1) }
                    let a = PDFAnnotation(bounds: all, forType: .highlight, withProperties: nil)
                    a.quadrilateralPoints = lines.flatMap { r -> [NSValue] in
                        let o = CGRect(x: r.minX - all.minX, y: r.minY - all.minY, width: r.width, height: r.height)
                        return [NSValue(point: CGPoint(x: o.minX, y: o.maxY)), NSValue(point: CGPoint(x: o.maxX, y: o.maxY)),
                                NSValue(point: CGPoint(x: o.minX, y: o.minY)), NSValue(point: CGPoint(x: o.maxX, y: o.minY))]
                    }
                    a.color = colors[n % colors.count].withAlphaComponent(0.5)
                    // without a name PDFKit writes the full name of whoever builds the app into the PDF
                    a.userName = "Passage sample library"
                    if parts.count > 1 { a.contents = parts[1] }
                    pg.addAnnotation(a)
                    placed.append((m["key"] ?? "", n, pg.label ?? String(pageIndex + 1), words))
                }
                pdf = doc.dataRepresentation() ?? pdf
            }
            if m["scan"] == "yes", let s = scan(pdf) { pdf = s }
            try pdf.write(to: papersDir.appendingPathComponent(paper.file))

            let ppl = people(m["authors"] ?? "")
            let key = m["key"] ?? ""
            bib.append("""
            @article{\(key),
              author = {\(ppl.map { "\($0.family), \($0.given)" }.joined(separator: " and "))},
              title = {\(m["title"] ?? "")},
              journal = {\(m["journal"] ?? "")},
              year = {\(m["year"] ?? "")},
              volume = {\(m["volume"] ?? "")},
              number = {\(m["issue"] ?? "")},
              pages = {1--\(pages)},
              doi = {\(m["doi"] ?? "")},
              note = {Fictional sample for Passage}
            }
            """)
            sidecar.append(["file": paper.file, "title": m["title"] ?? "", "authors": ppl.map(\.family), "year": m["year"] ?? "", "citekey": key])
        }
        try bib.joined(separator: "\n\n").write(to: papersDir.appendingPathComponent("sample.bib"), atomically: true, encoding: .utf8)
        try JSONSerialization.data(withJSONObject: sidecar, options: [.prettyPrinted, .sortedKeys]).write(to: papersDir.appendingPathComponent("library.json"))

        // notes: the seminar notes become a Word document, the rest stay as they are
        for f in files where f.lastPathComponent.contains(" ") || f.pathExtension == "txt" {
            let text = try String(contentsOf: f, encoding: .utf8)
            if f.pathExtension == "md" {
                let doc = NSMutableAttributedString()
                for para in text.components(separatedBy: "\n\n") {
                    let t = para.trimmingCharacters(in: .whitespacesAndNewlines)
                    let heading = t.hasPrefix("# ")
                    doc.append(NSAttributedString(string: (heading ? String(t.dropFirst(2)) : t) + "\n\n",
                                                  attributes: [.font: heading ? NSFont.boldSystemFont(ofSize: 14) : NSFont.systemFont(ofSize: 12)]))
                }
                let data = try doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
                try data.write(to: notesDir.appendingPathComponent(f.deletingPathExtension().lastPathComponent + ".docx"))
            } else {
                try text.write(to: notesDir.appendingPathComponent(f.lastPathComponent), atomically: true, encoding: .utf8)
            }
        }
        for f in (try? fm.contentsOfDirectory(at: source.appendingPathComponent("drafts"), includingPropertiesForKeys: nil)) ?? []
        where f.pathExtension == "md" {
            try fm.copyItem(at: f, to: draftsDir.appendingPathComponent(f.lastPathComponent))
        }
        // reading plan and matrix rows for the sample papers; due dates are days from the day of installing
        try? fm.copyItem(at: source.appendingPathComponent("study.json"), to: root.appendingPathComponent("study.json"))
        try writeSeed(source: source, root: root, placed: placed)
        try """
        Passage sample library

        Every paper, author, journal and DOI here is fictional. The texts were written for Passage: Find and Cite
        to show search by meaning, scanned pages, highlights, Word notes, APA 7 citations and the submission check.
        DOIs use the 10.5555 prefix reserved for examples. You may delete this folder at any time.
        """.write(to: root.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
    }

    /// chapters.json and digests.json for the sample: which highlight belongs to which thesis chapter, and the summary and
    /// topic tags an on-device reading would give it. Keys are computed the way the app computes them, from the highlight itself.
    static func writeSeed(source: URL, root: URL, placed: [(key: String, index: Int, page: String, text: String)]) throws {
        struct Item: Decodable { var c: Int?; var s: String?; var t: String?; var m: String?; var r: String?; var g: [String]? }
        struct Seed: Decodable { var chapters: [String]; var items: [String: [Item]] }
        guard let data = try? Data(contentsOf: source.appendingPathComponent("seed.json")), let seed = try? JSONDecoder().decode(Seed.self, from: data) else { return }
        var book = ChapterBook()
        let ids = seed.chapters.enumerated().map { "sample-chapter-\($0.offset + 1)" }
        book.chapters = zip(ids, seed.chapters).map { .init(id: $0, name: $1) }
        var digests: [String: PassageDigest] = [:]
        for h in placed {
            guard let item = seed.items[h.key], h.index < item.count else { continue }
            let it = item[h.index], key = HitKey.stable(citekey: h.key, page: h.page, text: h.text)
            if let c = it.c, c < ids.count { book.filed[key] = ids[c] }
            digests[key] = PassageDigest(summary: it.s ?? "", thesis: it.t ?? PassageDigest.notStated, method: it.m ?? PassageDigest.notStated,
                                         results: it.r ?? PassageDigest.notStated, tags: PassageDigest.cleanTags(it.g ?? []))
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(book).write(to: root.appendingPathComponent("chapters.json"))
        try enc.encode(digests).write(to: root.appendingPathComponent("digests.json"))
    }

    // MARK: in the app

    static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent(folderName) }
    static var installed: URL { Library.shared.supportDir.appendingPathComponent(folderName) }
    /// True for a sample library in any location (an earlier build may have put it elsewhere).
    static var isInstalled: Bool { Library.shared.pdfFolder?.hasSuffix("/\(folderName)/Papers") ?? false }

    /// Bumped when the sample content changes, so people already using the sample get the new papers and drafts.
    static let version = 4
    static func upgradeIfNeeded(lib: Library) {
        guard isInstalled, UserDefaults.standard.integer(forKey: "sample.version") < version else { return }
        install(lib: lib)
    }

    /// Copies the sample library next to the index and makes it the PDF and notes source. Earlier choices are kept
    /// and come back with Remove Sample Library.
    static func install(lib: Library) {
        let fm = FileManager.default
        guard let src = bundled, fm.fileExists(atPath: src.path) else { return }
        try? fm.removeItem(at: installed)
        guard (try? fm.copyItem(at: src, to: installed)) != nil else { return }
        let d = UserDefaults.standard
        if !isInstalled {
            d.set(lib.pdfFolder, forKey: "sample.previousPDF"); d.set(lib.notesFolder, forKey: "sample.previousNotes")
            // park the user's own folder bookmarks, or they would replace the sample at the next launch
            for k in ["pdfFolder", "notesFolder"] {
                d.set(d.data(forKey: "bookmark.\(k)"), forKey: "sample.bookmark.\(k)")
                d.removeObject(forKey: "bookmark.\(k)")
            }
        }
        lib.pdfFolder = installed.appendingPathComponent("Papers").path
        lib.notesFolder = installed.appendingPathComponent("Notes").path
        // the sample drafts go to the drafts folder so they open in the editor; dates are set to today
        var added = d.stringArray(forKey: "sample.draftsAdded") ?? []
        for draft in (try? fm.contentsOfDirectory(at: installed.appendingPathComponent("Drafts"), includingPropertiesForKeys: nil)) ?? [] {
            let target = Drafts.shared.folder.appendingPathComponent(draft.lastPathComponent)
            guard !fm.fileExists(atPath: target.path), var text = try? String(contentsOf: draft, encoding: .utf8) else { continue }
            text = DraftText.fillSample(text)
            if (try? text.write(to: target, atomically: true, encoding: .utf8)) != nil, !added.contains(draft.lastPathComponent) {
                added.append(draft.lastPathComponent)
            }
        }
        // only the drafts the sample really added are removed with it; a draft of the student's own with the same name stays
        d.set(added, forKey: "sample.draftsAdded")
        Drafts.shared.refresh()
        seedStudy()
        seedThesis()
        // the seven steps start folded under Show (0.12), so the reading and the drafts are on the first screen
        d.set(false, forKey: "sample.tourVisible")
        d.set(version, forKey: "sample.version")
        lib.startIndexing()
    }

    /// Reading statuses, due dates and a few matrix rows, so the Reading List, Matrix and Dashboard are not empty.
    static func seedStudy() {
        struct Seed: Decodable { var status: String?; var dueInDays: Int?; var sample: String?; var method: String?; var findings: String? }
        guard let data = try? Data(contentsOf: installed.appendingPathComponent("study.json")),
              let seeds = try? JSONDecoder().decode([String: Seed].self, from: data) else { return }
        var entries = Study.shared.entries
        let today = Calendar.current.startOfDay(for: Date())
        for (key, s) in seeds {
            var e = StudyEntry()
            e.status = s.status ?? "none"
            e.due = s.dueInDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
            e.sample = s.sample ?? ""; e.method = s.method ?? ""; e.findings = s.findings ?? ""
            entries[key] = e
        }
        Study.shared.entries = entries   // no reminders are scheduled for sample papers
        UserDefaults.standard.set(Array(seeds.keys), forKey: "sample.studyKeys")
    }

    /// The thesis chapters, the highlights filed under them and the readings that come with the sample.
    static func seedThesis() {
        let d = UserDefaults.standard, dir = installed
        if let data = try? Data(contentsOf: dir.appendingPathComponent("chapters.json")), let b = try? JSONDecoder().decode(ChapterBook.self, from: data) {
            Task { @MainActor in
                var book = Chapters.shared.book
                for c in b.chapters where !book.chapters.contains(where: { $0.id == c.id }) { book.chapters.append(c) }
                for (k, v) in b.filed { book.filed[k] = v }
                Chapters.shared.book = book
            }
            d.set(b.chapters.map { $0.id }, forKey: "sample.chapterIDs"); d.set(Array(b.filed.keys), forKey: "sample.filedKeys")
        }
        if let data = try? Data(contentsOf: dir.appendingPathComponent("digests.json")), let items = try? JSONDecoder().decode([String: PassageDigest].self, from: data) {
            Task { @MainActor in Digests.shared.add(items) }
            d.set(Array(items.keys), forKey: "sample.digestKeys")
        }
    }

    static func removeThesis() {
        let d = UserDefaults.standard
        let ids = d.stringArray(forKey: "sample.chapterIDs") ?? [], filed = d.stringArray(forKey: "sample.filedKeys") ?? [], keys = d.stringArray(forKey: "sample.digestKeys") ?? []
        Task { @MainActor in
            var book = Chapters.shared.book
            for k in filed { book.filed[k] = nil }
            for id in ids { book.remove(id) }
            Chapters.shared.book = book
            Digests.shared.remove(keys: keys)
        }
        for k in ["sample.chapterIDs", "sample.filedKeys", "sample.digestKeys"] { d.removeObject(forKey: k) }
    }

    /// The sample drafts in the drafts folder, by the names they were installed under.
    static var draftNames: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: (bundled ?? installed).appendingPathComponent("Drafts").path)) ?? []).filter { $0.hasSuffix(".md") }
    }

    static func remove(lib: Library) {
        let d = UserDefaults.standard
        // everything the sample added goes with it: reading plan, matrix rows and the sample drafts (to the Trash)
        var entries = Study.shared.entries
        for k in d.stringArray(forKey: "sample.studyKeys") ?? [] { entries[k] = nil }
        Study.shared.entries = entries
        removeThesis()
        d.removeObject(forKey: "sample.studyKeys"); d.removeObject(forKey: "sample.tourVisible"); d.removeObject(forKey: "sample.tourDone")
        // a sample installed by an earlier version kept no list; then the bundled names are used, as before
        for name in d.stringArray(forKey: "sample.draftsAdded") ?? draftNames {
            let u = Drafts.shared.folder.appendingPathComponent((name as NSString).lastPathComponent)
            if FileManager.default.fileExists(atPath: u.path) { Drafts.shared.delete(u) }
        }
        d.removeObject(forKey: "sample.draftsAdded")
        lib.pdfFolder = nil; lib.notesFolder = nil
        for k in ["pdfFolder", "notesFolder"] {
            d.set(d.data(forKey: "sample.bookmark.\(k)"), forKey: "bookmark.\(k)")
            d.removeObject(forKey: "sample.bookmark.\(k)")
        }
        lib.pdfFolder = d.string(forKey: "sample.previousPDF")
        lib.notesFolder = d.string(forKey: "sample.previousNotes")
        if let p = lib.pdfFolder { _ = Access.restore("pdfFolder"); lib.pdfFolder = p }
        if let n = lib.notesFolder { _ = Access.restore("notesFolder"); lib.notesFolder = n }
        try? FileManager.default.removeItem(at: installed)
        lib.startIndexing()
    }
}
