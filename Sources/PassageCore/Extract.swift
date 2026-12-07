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

    struct PDFResult { var chunks: [Chunk]; var title: String?; var author: String?; var pageCount: Int; var ocrPages = 0 }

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

    static func pdf(at url: URL, includeFileAnnotations: Bool = true) -> PDFResult? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var chunks: [Chunk] = []
        var inReferences = false

        // scanned pages: render one by one (PDFKit is not thread safe), recognise text in parallel
        // A rendered page takes 20 to 30 MB, so pages are handled a few at a time: a scanned book of 500 pages
        // would otherwise need more than 10 GB before the first page is read.
        var ocrText: [Int: String] = [:]
        let lock = NSLock()
        let scanned = (0..<doc.pageCount).filter { pi in doc.page(at: pi).map(needsOCR) ?? false }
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

        for pi in 0..<doc.pageCount {
            guard let page = doc.page(at: pi) else { continue }
            let label = page.label ?? String(pi + 1)
            if !inReferences, let raw = ocrText[pi] ?? page.string {
                var bodyLines: [String] = []
                for line in raw.components(separatedBy: .newlines) {
                    let norm = line.trimmingCharacters(in: .whitespaces).lowercased()
                        .replacingOccurrences(of: #"^[0-9ivx]+\.?\s+"#, with: "", options: .regularExpression)
                    if referenceHeadings.contains(norm) && pi > 0 { inReferences = true; break }
                    bodyLines.append(line)
                }
                let text = clean(bodyLines.joined(separator: "\n"))
                for group in passages(from: sentences(text)) {
                    chunks.append(Chunk(kind: "text", pageLabel: label, pageIndex: pi,
                                        text: group.joined(separator: " "), comment: nil, sentences: group))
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
                         pageCount: doc.pageCount, ocrPages: ocrText.count)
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
