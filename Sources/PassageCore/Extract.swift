import Foundation
import PDFKit
import NaturalLanguage
import Vision
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

enum Extract {
    #if canImport(AppKit)
    static func point(_ v: NSValue) -> CGPoint { v.pointValue }
    #else
    static func point(_ v: NSValue) -> CGPoint { v.cgPointValue }
    #endif

    /// Lines that start the reference list; text after them is not indexed.
    static let referenceHeadings: Set<String> = ["references", "bibliography", "works cited", "literature cited", "reference list"]

    /// Raised when the way text is read from PDFs changes; an index made by an older way is read again.
    nonisolated(unsafe) static var useOCRia = false
    static let version = "2"

    /// Lines with letters only, digits and spacing removed: the same running head on page 3 and page 4 compares equal.
    static func lineKey(_ line: String) -> String {
        line.lowercased().filter { $0.isLetter || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }

    /// Running heads and footers: lines among the first or last three of a page that recur on at least three pages
    /// and on at least a third of them (journal name, short title, "Downloaded from...").
    static func repeatedLines(_ pages: [[String]]) -> Set<String> {
        guard pages.count >= 3 else { return [] }
        var seen: [String: Int] = [:]
        for lines in pages {
            let t = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let edge = Set((t.prefix(3) + t.suffix(3)).map(lineKey).filter { $0.count >= 4 })
            for k in edge { seen[k, default: 0] += 1 }
        }
        return Set(seen.filter { $0.value >= 3 && $0.value * 3 >= pages.count }.keys)
    }

    /// The running text of a page, without the lines that are not part of it: page numbers, running heads,
    /// headings ("Abstract", "1. Introduction"), and on the first page the title and author lines above the abstract.
    /// Sentences are found after the lines are joined, so a heading left in would be glued to the next sentence
    /// and end up in a copied quote.
    ///
    /// A line counts as a heading when it is short (8 words or fewer), starts with a capital or a number, does not end
    /// like a sentence or on a word like "by" or "the", is clearly shorter than the text after it, and stands between
    /// paragraphs: the line before it ended a sentence (or there is none) and the line after starts with a capital.
    /// A short line in the middle of a paragraph, or the first line of a narrow column, is kept.
    static func bodyLines(_ raw: [String], firstPage: Bool, repeated: Set<String> = []) -> [String] {
        var lines = raw.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if firstPage, let a = lines.prefix(40).firstIndex(where: { lineKey($0) == "abstract" || $0.lowercased().hasPrefix("abstract ")
                                                                    || $0.lowercased().hasPrefix("abstract:") || $0.lowercased().hasPrefix("abstract.") }) {
            let rest = lines[a].dropFirst("abstract".count).drop { $0 == ":" || $0 == "." || $0 == " " || $0 == "\u{2014}" }
            lines = (rest.isEmpty ? [] : [String(rest)]) + Array(lines[(a + 1)...])
        }
        func endsSentence(_ s: String) -> Bool {
            guard let c = s.last else { return true }
            return ".?!:;\u{201D}\")]".contains(c)
        }
        func startsUpper(_ s: String) -> Bool { s.first.map { $0.isUppercase || $0.isNumber } ?? false }
        let joining: Set<String> = ["a", "an", "the", "and", "or", "but", "of", "to", "in", "on", "at", "by", "for", "with",
                                    "from", "as", "that", "which", "who", "is", "are", "was", "were", "be", "than", "their", "its"]
        func endsOnJoiningWord(_ s: String) -> Bool { s.split(separator: " ").last.map { joining.contains($0.lowercased()) } ?? false }
        var out: [String] = []
        var prevEnded = true   // the line before ended a sentence, or was left out itself
        for (i, line) in lines.enumerated() {
            let words = wordCount(line)
            let next = i + 1 < lines.count ? lines[i + 1] : nil
            let pageNumber = line.range(of: #"^(page\s+)?[0-9ivxlc]{1,5}$"#, options: [.regularExpression, .caseInsensitive]) != nil
            let running = repeated.contains(lineKey(line))
            let after = lines[min(i + 1, lines.count)..<min(i + 3, lines.count)].map(\.count).max() ?? 0
            let shorter = next == nil || Double(line.count) < Double(after) * 0.75
            let heading = words <= 8 && startsUpper(line) && !endsSentence(line) && !endsOnJoiningWord(line)
                && shorter && prevEnded && (next.map(startsUpper) ?? true)
            if pageNumber || running || heading { prevEnded = true; continue }
            out.append(line)
            prevEnded = endsSentence(line)
        }
        return out
    }

    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\u{00AD}", with: "")
        // join words hyphenated across lines: "retrie-\nval" -> "retrieval"
        t = t.replacingOccurrences(of: #"(\p{Ll})-\s*\n\s*(\p{Ll})"#, with: "$1$2", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sentences(_ text: String) -> [String] {
        let tok = NLTokenizer(unit: .sentence)
        tok.string = text
        var out: [String] = []
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let s = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        return out
    }

    static func wordCount(_ s: String) -> Int { s.split(whereSeparator: { $0.isWhitespace }).count }

    /// Groups sentences into passages of roughly 40 to 90 words with one sentence of overlap.
    static func passages(from sents: [String]) -> [[String]] {
        let usable = sents.filter { wordCount($0) >= 4 }
        var out: [[String]] = []
        var i = 0
        while i < usable.count {
            var group: [String] = []
            var words = 0
            var j = i
            while j < usable.count && (words < 40 || group.isEmpty) && words + wordCount(usable[j]) <= 110 {
                group.append(usable[j]); words += wordCount(usable[j]); j += 1
            }
            if group.isEmpty { group = [usable[j]]; j += 1 }
            if wordCount(group.joined(separator: " ")) >= 10 { out.append(group) }
            i = j >= usable.count ? j : max(i + 1, j - 1)
        }
        return out
    }

    struct PDFResult { var chunks: [Chunk]; var title: String?; var author: String?; var pageCount: Int; var ocrPages = 0; var engines:[Int:String] = [:] }

    /// A page counts as scanned when its text layer holds almost nothing.
    static func needsOCR(_ page: PDFPage) -> Bool {
        (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count < 25
    }

    /// Renders a page at about 200 dpi (longest side at most 3000 px).
    static func render(_ page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        let scale = min(200.0 / 72.0, 3000.0 / max(box.width, box.height, 1))
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        let img = page.thumbnail(of: size, for: .mediaBox)
        #if canImport(AppKit)
        var rect = CGRect(origin: .zero, size: size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return img.cgImage
        #endif
    }

    /// Apple Vision text recognition, on this Mac only. Lines come back in Vision's reading order.
    static func recognize(_ image: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Read tables from page pictures (0.10.0). Off unless the app turns it on; reading takes a few seconds per table page.
    nonisolated(unsafe) static var readTables = false

    /// Tables on one page, found with Vision's text boxes. Everything stays on this Mac.
    static func tables(on page: PDFPage) -> [Tables.Table] {
        guard let image = render(page) else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false      // numbers and codes must stay as printed
        req.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        // word by word: Vision joins the numbers of a table row into one line, but it can box each word
        var boxes: [Tables.Box] = []
        for o in req.results ?? [] {
            guard let rec = o.topCandidates(1).first else { continue }
            let str = rec.string
            var i = str.startIndex
            while i < str.endIndex {
                while i < str.endIndex, str[i].isWhitespace { i = str.index(after: i) }
                var j = i
                while j < str.endIndex, !str[j].isWhitespace { j = str.index(after: j) }
                if i < j, let r = try? rec.boundingBox(for: i..<j)?.boundingBox {
                    boxes.append(Tables.Box(text: String(str[i..<j]), x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)))
                }
                i = j
            }
        }
        return Tables.find(in: boxes)
    }

    static func pdf(at url: URL, includeFileAnnotations: Bool = true) -> PDFResult? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var chunks: [Chunk] = []
        var inReferences = false

        // scanned pages: render one by one (PDFKit is not thread safe), recognise text in parallel
        // A rendered page takes 20 to 30 MB, so pages are handled a few at a time: a scanned book of 500 pages
        // would otherwise need more than 10 GB before the first page is read.
        var ocrText: [Int: String] = [:]
        var engines:[Int:String] = [:]
        let lock = NSLock()
        var scanned = (0..<doc.pageCount).filter { pi in doc.page(at: pi).map(needsOCR) ?? false }
        #if os(macOS)
        for i in 0..<doc.pageCount where FileManager.default.fileExists(atPath:OCRia.file(url,i).path) {
            if let page=doc.page(at:i), let item=OCRia.saved(url,i,page) {
                ocrText[i]=item.text
                engines[i]="reviewed/"+item.engine
            }
        }
        if useOCRia {
            for i in scanned where ocrText[i] == nil {
                if let text = OCRia.scan(url,index:i) { ocrText[i] = text; engines[i]="OCRia" }
            }
        }
        scanned.removeAll { ocrText[$0] != nil }
        #endif
        let batch = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        for start in stride(from: 0, to: scanned.count, by: batch) {
            autoreleasepool {
                var images: [(Int, CGImage)] = []
                for pi in scanned[start..<min(start + batch, scanned.count)] {
                    if let page = doc.page(at: pi), let img = render(page) { images.append((pi, img)) }
                }
                DispatchQueue.concurrentPerform(iterations: images.count) { i in
                    let text = recognize(images[i].1)
                    lock.lock(); ocrText[images[i].0] = text; lock.unlock()
                }
            }
        }

        let pageLines: [[String]] = (0..<doc.pageCount).map { pi in
            (ocrText[pi] ?? doc.page(at: pi)?.string ?? "").components(separatedBy: .newlines)
        }
        let repeated = repeatedLines(pageLines)
        for pi in 0..<doc.pageCount {
            guard let page = doc.page(at: pi) else { continue }
            let label = page.label ?? String(pi + 1)
            if !inReferences, ocrText[pi] != nil || page.string != nil {
                var lines: [String] = []
                for line in pageLines[pi] {
                    let norm = line.trimmingCharacters(in: .whitespaces).lowercased()
                        .replacingOccurrences(of: #"^[0-9ivx]+\.?\s+"#, with: "", options: .regularExpression)
                    if referenceHeadings.contains(norm) && pi > 0 { inReferences = true; break }
                    lines.append(line)
                }
                #if os(macOS)
                let extracted = readTables && ocrText[pi] != nil ? OCRia.tables(&lines) : []
                #endif
                let text = clean(bodyLines(lines, firstPage: pi == 0, repeated: repeated).joined(separator: "\n"))
                let reviewed = engines[pi]?.hasPrefix("reviewed/") == true
                var groups = passages(from: sentences(text))
                if reviewed || (groups.isEmpty && ocrText[pi] != nil) {
                    let words = lines.joined(separator:" ").split(whereSeparator: { $0.isWhitespace })
                    groups = stride(from:0,to:words.count,by:95).map { start in
                        [words[start..<min(start+95,words.count)].joined(separator:" ")]
                    }
                }
                for group in groups {
                    chunks.append(Chunk(kind: "text", pageLabel: label, pageIndex: pi,
                                        text: group.joined(separator: " "), comment: nil, sentences: group))
                }
                #if os(macOS)
                if readTables && ocrText[pi] != nil {
                    for table in extracted {
                        let s = Tables.sentences(table)
                        if !s.isEmpty { chunks.append(Chunk(kind:"table",pageLabel:label,pageIndex:pi,text:Tables.markdown(table),comment:nil,sentences:s)) }
                    }
                }
                #endif
                if readTables, ocrText[pi] == nil, Tables.looksTabular(lines: pageLines[pi]) {
                    autoreleasepool {
                        for t in tables(on: page) {
                            let sents = Tables.sentences(t)
                            guard !sents.isEmpty else { continue }
                            chunks.append(Chunk(kind: "table", pageLabel: label, pageIndex: pi, text: Tables.markdown(t), comment: nil, sentences: sents))
                        }
                    }
                }
            }
            if includeFileAnnotations {
                for a in page.annotations {
                    let type = a.type ?? ""
                    let note = a.contents?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if type == "Highlight" || type == "Underline" || type == "StrikeOut" {
                        let quoted = clean(highlightedText(a, on: page))
                        guard wordCount(quoted) >= 2 else { continue }
                        var units = [quoted]
                        if let note, !note.isEmpty { units.append(note) }
                        chunks.append(Chunk(kind: "highlight", pageLabel: label, pageIndex: pi,
                                            text: quoted, comment: (note?.isEmpty ?? true) ? nil : note, sentences: units))
                    } else if (type == "Text" || type == "FreeText"), let note, wordCount(note) >= 2 {
                        chunks.append(Chunk(kind: "comment", pageLabel: label, pageIndex: pi,
                                            text: note, comment: nil, sentences: sentences(note)))
                    }
                }
            }
        }
        let attrs = doc.documentAttributes ?? [:]
        return PDFResult(chunks: chunks,
                         title: (attrs[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 },
                         author: (attrs[PDFDocumentAttribute.authorAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 },
                         pageCount: doc.pageCount, ocrPages: ocrText.count, engines:engines)
    }

    /// Text under a highlight. Highlights over several lines carry one quadrilateral per line (relative to the
    /// annotation's origin); reading each line on its own avoids picking up text outside the marked part.
    static func highlightedText(_ a: PDFAnnotation, on page: PDFPage) -> String {
        let q = (a.quadrilateralPoints ?? []).compactMap { ($0 as? NSValue).map(Extract.point) }
        guard q.count >= 4, q.count % 4 == 0 else { return page.selection(for: a.bounds)?.string ?? "" }
        var parts: [String] = []
        for i in stride(from: 0, to: q.count, by: 4) {
            let pts = q[i..<i + 4]
            let xs = pts.map(\.x), ys = pts.map(\.y)
            var r = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            r = r.offsetBy(dx: a.bounds.minX, dy: a.bounds.minY).insetBy(dx: 0, dy: r.height * 0.25)
            if let t = page.selection(for: r)?.string { parts.append(t) }
        }
        return parts.joined(separator: " ")
    }

    static func pdfAttributes(at url: URL) -> (title: String?, author: String?)? {
        guard let doc = PDFDocument(url: url) else { return nil }
        let attrs = doc.documentAttributes ?? [:]
        return ((attrs[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 },
                (attrs[PDFDocumentAttribute.authorAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    static let wordExtensions: Set<String> = ["docx", "doc", "rtf", "odt"]
    static let noteExtensions: Set<String> = Set(["md", "markdown", "txt"]).union(wordExtensions)

    /// Plain text of a Word (.docx, .doc), RTF or OpenDocument file, read by macOS's own text system
    /// (no helper process, so it also works in the App Sandbox).
    static func wordText(at url: URL) -> String? {
        #if os(macOS)
        let types: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument]
        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        if let t = types[url.pathExtension.lowercased()] { opts[.documentType] = t }
        return (try? NSAttributedString(url: url, options: opts, documentAttributes: nil))?.string
        #else
        // iPadOS reads RTF but not Word or OpenDocument: those go through Passage's own reader. Binary .doc
        // (Word 97 to 2003) is not read on iPad.
        switch url.pathExtension.lowercased() {
        case "docx", "odt": return WordReader.text(at: url)
        case "rtf": return (try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                    documentAttributes: nil))?.string
        default: return nil
        }
        #endif
    }

    /// The whole text of a note, for showing it: Word, RTF and OpenDocument through `wordText`, others as UTF-8.
    static func noteText(at url: URL) -> String? {
        wordExtensions.contains(url.pathExtension.lowercased()) ? wordText(at: url) : try? String(contentsOf: url, encoding: .utf8)
    }

    /// Notes from Word, RTF, OpenDocument or plain text: paragraphs grouped into passages of
    /// about 40 to 110 words; long paragraphs are split by sentences.
    static func document(at url: URL) -> [Chunk]? {
        let ext = url.pathExtension.lowercased()
        let text: String?
        if wordExtensions.contains(ext) { text = wordText(at: url) }
        else { text = try? String(contentsOf: url, encoding: .utf8) }
        guard let text else { return nil }
        var chunks: [Chunk] = []
        var buffer: [String] = []
        func flush() {
            let joined = buffer.joined(separator: " ")
            if wordCount(joined) >= 6 {
                let sents = sentences(joined)
                // paragraphs keep their line breaks so headings stay on their own line when shown
                chunks.append(Chunk(kind: "md", pageLabel: nil, pageIndex: nil, text: buffer.joined(separator: "\n"), comment: nil,
                                    sentences: sents.isEmpty ? [joined] : sents))
            }
            buffer = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let para = clean(raw)
            if para.isEmpty { continue }
            let n = wordCount(para)
            if n > 110 {
                flush()
                for group in passages(from: sentences(para)) {
                    chunks.append(Chunk(kind: "md", pageLabel: nil, pageIndex: nil, text: group.joined(separator: " "),
                                        comment: nil, sentences: group))
                }
                continue
            }
            // a short line without final punctuation is a heading: it starts a new passage and stays with it
            let isHeading = n <= 8 && !(para.last.map { ".!?;,".contains($0) } ?? false)
            if isHeading || wordCount(buffer.joined(separator: " ")) + n > 110 { flush() }
            buffer.append(para)
            if wordCount(buffer.joined(separator: " ")) >= 40 { flush() }
        }
        flush()
        return chunks
    }

    /// Markdown notes: one chunk per paragraph (front matter skipped).
    static func markdown(at url: URL) -> [Chunk] {
        guard var s = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        s = LiteratureNote.withoutPassageBlock(s)   // literature notes written by Passage: only the student's own text
        if s.hasPrefix("---"), let end = s.range(of: "\n---", range: s.index(s.startIndex, offsetBy: 3)..<s.endIndex) {
            s = String(s[end.upperBound...])
        }
        return s.components(separatedBy: "\n\n").compactMap { para in
            let t = clean(para.replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression))
            guard wordCount(t) >= 6 else { return nil }
            let sents = sentences(t)
            return Chunk(kind: "md", pageLabel: nil, pageIndex: nil, text: t, comment: nil, sentences: sents.isEmpty ? [t] : sents)
        }
    }
}
