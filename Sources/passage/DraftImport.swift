import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Brings a paper that was started somewhere else into Passage as a draft: Word, RTF, OpenDocument, HTML,
/// Markdown or plain text. The title page becomes the paper details, headings follow APA 7 levels (centered bold
/// is a heading, flush left bold a subheading, bold italic a small heading), indented paragraphs are block
/// quotes, and (Author, Year) citations are linked to works in the library. The reference list is left out:
/// Passage builds it from the citations. The original file is never changed.
enum DraftImport {
    static let extensions = ["docx", "doc", "rtf", "rtfd", "odt", "html", "htm", "md", "markdown", "txt", "text"]

    struct Report {
        var title = ""
        var details: [String] = []
        var headings = 0, paragraphs = 0, quotes = 0, lists = 0
        var citations = 0, linked = 0
        var referenceEntries = 0
        var skippedMedia = false

        func summary(file: String) -> String {
            var lines: [String] = []
            lines.append(details.isEmpty ? "No title page found: fill in the paper details at the top of the draft."
                                         : "Paper details found: " + details.joined(separator: ", ") + ".")
            var parts: [String] = []
            if headings > 0 { parts.append("\(headings) heading\(headings == 1 ? "" : "s")") }
            parts.append("\(paragraphs) paragraph\(paragraphs == 1 ? "" : "s")")
            if quotes > 0 { parts.append("\(quotes) block quote\(quotes == 1 ? "" : "s")") }
            if lists > 0 { parts.append("\(lists) list\(lists == 1 ? "" : "s")") }
            lines.append("Text: " + parts.joined(separator: ", ") + ".")
            if citations > 0 {
                lines.append("Citations: \(linked) of \(citations) linked to works in your library." + (linked < citations ? " The others stay as written; they are not checked until you cite them from your library." : ""))
            }
            if referenceEntries > 0 {
                lines.append("The reference list (\(referenceEntries) \(referenceEntries == 1 ? "entry" : "entries")) was left out. Passage builds it from the citations.")
            }
            if skippedMedia { lines.append("Images and tables are not imported.") }
            lines.append("\u{201C}\(file)\u{201D} itself was not changed.")
            return lines.joined(separator: "\n")
        }
    }

    enum ImportError: Error, CustomStringConvertible {
        case unreadable(String), empty
        var description: String {
            switch self {
            case .unreadable(let n): return "\(n) could not be read."
            case .empty: return "There is no text in this file."
            }
        }
    }

    // MARK: reading

    /// Paragraphs of a styled document with what the structure depends on.
    struct Para {
        enum Kind { case body, bullet, number, pageBreak }
        var kind: Kind = .body
        var plain = ""            // text without markers
        var marked = ""           // text with **bold** and *italic*
        var size: CGFloat = 0
        var allBold = false, allItalic = false, centered = false
        var head: CGFloat = 0, first: CGFloat = 0
    }

    static func attributed(at url: URL) -> NSAttributedString? {
        let types: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "rtfd": .rtfd,
                                                              "odt": .openDocument, "html": .html, "htm": .html]
        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        if let t = types[url.pathExtension.lowercased()] { opts[.documentType] = t }
        return try? NSAttributedString(url: url, options: opts, documentAttributes: nil)
    }

    private static let markerRE = try! NSRegularExpression(pattern: #"^\s*(?:([•◦▪‣●○*\-])|(\d{1,2}[.)])|([a-z][.)]))\s+"#)

    static func paragraphs(of attr: NSAttributedString, report: inout Report) -> [Para] {
        let whole = attr.string as NSString
        var ranges: [NSRange] = []
        whole.enumerateSubstrings(in: NSRange(location: 0, length: whole.length), options: .byParagraphs) { _, r, _, _ in ranges.append(r) }
        var out: [Para] = []
        for r in ranges {
            let sub = attr.attributedSubstring(from: r)
            var segs: [(text: String, bold: Bool, italic: Bool)] = []
            var size: CGFloat = 0
            var style: NSParagraphStyle?
            sub.enumerateAttributes(in: NSRange(location: 0, length: sub.length)) { attrs, rr, _ in
                var t = (sub.string as NSString).substring(with: rr)
                if t.contains("\u{FFFC}") { report.skippedMedia = true; t = t.replacingOccurrences(of: "\u{FFFC}", with: "") }
                t = t.replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\u{000B}", with: " ")
                    .replacingOccurrences(of: "\t", with: " ")
                guard !t.isEmpty else { return }
                let font = attrs[.font] as? NSFont
                let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
                if style == nil { style = attrs[.paragraphStyle] as? NSParagraphStyle }
                if size == 0, !t.trimmingCharacters(in: .whitespaces).isEmpty, let font { size = font.pointSize }
                segs.append((t, traits.contains(.boldFontMask), traits.contains(.italicFontMask)))
            }
            var text = segs.map(\.text).joined()
            // page breaks arrive as form feeds, before or after the text of the paragraph
            let breakBefore = text.hasPrefix("\u{0C}")
            let breakAfter = !breakBefore && text.contains("\u{0C}")
            if text.contains("\u{0C}") {
                text = text.replacingOccurrences(of: "\u{0C}", with: "")
                segs = segs.map { ($0.text.replacingOccurrences(of: "\u{0C}", with: ""), $0.bold, $0.italic) }.filter { !$0.0.isEmpty }
            }
            if breakBefore { out.append(Para(kind: .pageBreak)) }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(para(segs, size: size, style: style))
            } else if !breakBefore && !breakAfter {
                // an empty paragraph: nothing to keep
            }
            if breakAfter { out.append(Para(kind: .pageBreak)) }
        }
        return out
    }

    private static func para(_ segsIn: [(text: String, bold: Bool, italic: Bool)], size: CGFloat, style: NSParagraphStyle?) -> Para {
        var segs = segsIn
        // blanks between two styled words take the style of their neighbours
        for i in segs.indices where segs[i].text.trimmingCharacters(in: .whitespaces).isEmpty && i > 0 && i < segs.count - 1 {
            if segs[i - 1].bold == segs[i + 1].bold && segs[i - 1].italic == segs[i + 1].italic {
                segs[i].bold = segs[i - 1].bold; segs[i].italic = segs[i - 1].italic
            }
        }
        // merge neighbours with the same style
        var merged: [(text: String, bold: Bool, italic: Bool)] = []
        for s in segs {
            if let l = merged.last, l.bold == s.bold, l.italic == s.italic { merged[merged.count - 1].text += s.text } else { merged.append(s) }
        }
        let words = merged.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        var p = Para()
        p.size = size
        p.allBold = !words.isEmpty && words.allSatisfy(\.bold)
        p.allItalic = !words.isEmpty && words.allSatisfy(\.italic)
        p.centered = style?.alignment == .center
        p.head = style?.headIndent ?? 0
        p.first = style?.firstLineHeadIndent ?? 0
        p.plain = merged.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        var marked = ""
        for s in merged {
            let core = s.text.trimmingCharacters(in: .whitespaces)
            if core.isEmpty { marked += s.text; continue }
            let lead = String(s.text.prefix { $0 == " " }), trail = String(s.text.reversed().prefix { $0 == " " })
            let mark = s.bold && s.italic ? "***" : s.bold ? "**" : s.italic ? "*" : ""
            marked += lead + mark + core + mark + trail
        }
        p.marked = marked.trimmingCharacters(in: .whitespacesAndNewlines)
        // list markers: typed ("• text", "1. text") or from Word's numbering
        let listed = !(style?.textLists.isEmpty ?? true)
        let ns = p.plain as NSString
        if let m = markerRE.firstMatch(in: p.plain, range: NSRange(location: 0, length: ns.length)) {
            let numeric = m.range(at: 2).location != NSNotFound || m.range(at: 3).location != NSNotFound
            p.kind = numeric ? .number : .bullet
            p.plain = ns.substring(from: m.range.length).trimmingCharacters(in: .whitespaces)
            let mk = p.marked as NSString
            if let m2 = markerRE.firstMatch(in: p.marked, range: NSRange(location: 0, length: mk.length)) {
                p.marked = mk.substring(from: m2.range.length).trimmingCharacters(in: .whitespaces)
            }
        } else if listed {
            p.kind = .bullet
        }
        return p
    }

    // MARK: structure

    enum Block {
        case heading(Int, String), paragraph(String), quote(String), item(ordered: Bool, String), pageBreak
    }

    private static func isReferencesHeading(_ s: String) -> Bool {
        let t = s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
        return ["references", "reference list", "bibliography", "works cited", "literature cited"].contains(t)
    }

    /// Title page lines in the order APA 7 gives them, and how many paragraphs they took.
    static func titlePage(_ ps: [Para]) -> (fields: [String: String], leftover: [String], consumed: Int) {
        func words(_ s: String) -> Int { s.split(whereSeparator: \.isWhitespace).count }
        func short(_ p: Para) -> Bool { p.kind == .body && words(p.plain) <= 22 && !p.plain.hasSuffix(".") }
        var lead: [String] = []
        var consumed = 0
        if let pb = ps.firstIndex(where: { $0.kind == .pageBreak }), pb >= 2, pb <= 10,
           ps[..<pb].allSatisfy({ $0.kind == .body && words($0.plain) <= 25 }) {
            lead = ps[..<pb].map(\.plain); consumed = pb + 1
        } else {
            var n = 0
            while n < min(ps.count, 8), short(ps[n]), !(n > 0 && ps[n].plain == ps[0].plain) { n += 1 }
            if n >= 3 { lead = ps[..<n].map(\.plain); consumed = n }
        }
        guard !lead.isEmpty else { return ([:], [], 0) }
        var f: [String: String] = ["title": lead[0]]
        var rest: [String] = []
        let month = #"(?i)\b(jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|may|june?|july?|aug(ust)?|sep(t(ember)?)?|oct(ober)?|nov(ember)?|dec(ember)?)\b.*\d|\d{1,2}[/.\-]\d{1,2}[/.\-]\d{2,4}"#
        for t in lead.dropFirst() {
            if f["date"] == nil, t.range(of: month, options: .regularExpression) != nil { f["date"] = t }
            else if f["instructor"] == nil, t.range(of: #"^(Dr\.?|Prof\.?|Professor|Instructor)\b"#, options: .regularExpression) != nil { f["instructor"] = t }
            else if f["course"] == nil, t.range(of: #"^[A-Z]{2,5}[ \-]?\d{3,4}\b"#, options: .regularExpression) != nil { f["course"] = t }
            else if f["affiliation"] == nil, t.range(of: #"\b(Department|University|College|School|Institute|Faculty|Academy)\b"#, options: .regularExpression) != nil { f["affiliation"] = t }
            else { rest.append(t) }
        }
        if !rest.isEmpty { f["author"] = rest.removeFirst() }
        return (f, rest, consumed)
    }

    static func blocks(from ps: [Para], report: inout Report) -> (fields: [String: String], blocks: [Block]) {
        var ps = ps
        // dominant size of the text
        var weight: [CGFloat: Int] = [:]
        for p in ps where p.kind != .pageBreak { weight[(p.size * 2).rounded() / 2, default: 0] += p.plain.count }
        let body = weight.max { $0.value < $1.value }?.key ?? 12

        let tp = titlePage(ps)
        ps.removeFirst(tp.consumed)
        var out: [Block] = tp.leftover.map { Block.paragraph($0) }

        var inReferences = false
        for p in ps {
            if p.kind == .pageBreak { if !inReferences { out.append(.pageBreak) }; continue }
            let words = p.plain.split(whereSeparator: \.isWhitespace).count
            let headingLike = p.kind == .body && words <= 18 && p.plain.count <= 130 && !p.plain.hasSuffix(".") && !p.plain.hasSuffix(",")
            var level = 0
            if headingLike {
                if p.allBold { level = p.centered ? 1 : (p.allItalic ? 3 : 2) }
                else if p.size >= body * 1.5 { level = 1 }
                else if p.size >= body * 1.2 { level = 2 }
            }
            if level > 0 {
                if isReferencesHeading(p.plain) { inReferences = true; continue }
                if inReferences && level <= 2 && !isReferencesHeading(p.plain) { inReferences = false }
                if inReferences { report.referenceEntries += 1; continue }
                out.append(.heading(level, p.plain)); continue
            }
            if inReferences { report.referenceEntries += 1; continue }
            switch p.kind {
            case .bullet: out.append(.item(ordered: false, p.marked))
            case .number: out.append(.item(ordered: true, p.marked))
            default:
                if p.head >= 28 && p.first >= p.head - 1 { out.append(.quote(p.marked)) } else { out.append(.paragraph(p.marked)) }
            }
        }
        // APA repeats the title on the first page of the text
        if let t = tp.fields["title"] {
            var firstHeading = false
            if case .heading(1, _)? = out.first(where: { if case .pageBreak = $0 { return false }; return true }) { firstHeading = true }
            if !firstHeading { out.insert(.heading(1, t), at: 0) }
        }
        return (tp.fields, out)
    }

    static func markdown(_ blocks: [Block], report: inout Report) -> String {
        var out: [String] = []
        var list: [String] = []
        func flush() { if !list.isEmpty { out.append(list.joined(separator: "\n")); list = [] } }
        var ordered = 0
        for b in blocks {
            switch b {
            case .item(let o, let t):
                if let last = list.last, (last.hasPrefix("- ") && o) || (!last.hasPrefix("- ") && !o) { flush(); ordered = 0 }
                ordered += 1
                list.append(o ? "\(ordered). \(t)" : "- \(t)")
                if list.count == 1 { report.lists += 1 }
            default:
                flush(); ordered = 0
                switch b {
                case .heading(let l, let t): out.append(String(repeating: "#", count: l) + " " + t); report.headings += 1
                case .paragraph(let t): out.append(t); report.paragraphs += 1
                case .quote(let t): out.append("> " + t); report.quotes += 1
                case .pageBreak: out.append("\\newpage")
                case .item: break
                }
            }
        }
        flush()
        return out.joined(separator: "\n\n") + "\n"
    }

    // MARK: citations

    /// Works of the library by first author and year, so "(Ortega et al., 2023)" can become [@ortega2023lineup].
    /// Two works with the same first author and year are told apart by the letter after the year (2023a, 2023b),
    /// ordered by title as Passage orders them when it builds the reference list.
    struct CiteIndex {
        private var map: [String: Set<String>] = [:]
        init(refs: [String: RefMeta]) {
            var groups: [String: [RefMeta]] = [:]
            for r in refs.values {
                guard let family = r.authors.first?.family, let year = r.year else { continue }
                let y = DraftImport.yearDigits(year)
                var names = [DraftImport.norm(family)]
                if let last = family.split(separator: " ").last { names.append(DraftImport.norm(String(last))) }
                for n in Set(names) where !n.isEmpty { groups["\(n)|\(y)", default: []].append(r) }
            }
            for (k, list) in groups {
                map[k] = Set(list.map(\.key))
                if list.count > 1 {
                    let ordered = list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                    for (i, r) in ordered.enumerated() where i < 26 {
                        map[k + String(UnicodeScalar(UInt8(97 + i)))] = [r.key]
                    }
                }
            }
        }
        func key(family: String, year: String) -> String? {
            let digits = DraftImport.yearDigits(year)
            let suffix = DraftImport.yearSuffix(year)
            var names = [DraftImport.norm(family)]
            if let last = family.split(separator: " ").last { names.append(DraftImport.norm(String(last))) }
            for n in names {
                if !suffix.isEmpty, let s = map["\(n)|\(digits)\(suffix)"], s.count == 1 { return s.first }
                if let s = map["\(n)|\(digits)"], s.count == 1 { return s.first }
            }
            return nil
        }
    }

    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter }
    }
    static func yearDigits(_ y: String) -> String {
        y.lowercased().contains("n.d.") ? "nd" : String(y.filter(\.isNumber))
    }
    static func yearSuffix(_ y: String) -> String {
        guard !y.lowercased().contains("n.d."), let l = y.last, l.isLetter else { return "" }
        return String(l).lowercased()
    }

    private static let parenRE = try! NSRegularExpression(pattern: #"\(([^()\n]{4,260})\)"#)
    private static let pieceRE = try! NSRegularExpression(pattern: #"^(.+?),?\s+((?:19|20)\d{2}[a-z]?|n\.d\.)(?:,\s*((?:pp?\.|page)\s*[\d–\-,\s]+|\d+(?:[–\-]\d+)?))?\s*$"#)
    private static let narrativeRE = try! NSRegularExpression(pattern: #"([A-Z][\p{L}'’\-]+)(?: et al\.| (?:and|&) [A-Z][\p{L}'’\-]+)? \(((?:19|20)\d{2}[a-z]?)(?:,\s*((?:pp?\.|page)\s*[\d–\-,\s]+))?\)"#)

    private static func firstFamily(_ names: String) -> String {
        var n = names.replacingOccurrences(of: " et al.", with: "")
        n = n.components(separatedBy: CharacterSet(charactersIn: ",&;")).first ?? n
        if let r = n.range(of: " and ") { n = String(n[..<r.lowerBound]) }
        return n.trimmingCharacters(in: .whitespaces)
    }

    private static func location(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: CharacterSet(charactersIn: ", ")), !s.isEmpty else { return nil }
        let t = s.replacingOccurrences(of: #"^page\s*"#, with: "p. ", options: .regularExpression)
        return t.first?.isNumber == true ? "p. " + t : t
    }

    /// Links (Author, Year) and Author (Year) to library works; what it cannot match stays as written.
    static func link(_ text: String, index: CiteIndex, found: inout Int, linked: inout Int) -> String {
        var s = text
        // (Ortega et al., 2023, p. 1) and (Ortega, 2023; Smith & Lee, 2020)
        for m in parenRE.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).reversed() {
            let inner = (s as NSString).substring(with: m.range(at: 1))
            guard inner.range(of: #"(19|20)\d{2}|n\.d\."#, options: .regularExpression) != nil else { continue }
            var parts: [String] = []
            var ok = true
            for piece in inner.components(separatedBy: ";") {
                let t = piece.trimmingCharacters(in: .whitespaces)
                guard let pm = pieceRE.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) else { ok = false; break }
                let names = (t as NSString).substring(with: pm.range(at: 1)), year = (t as NSString).substring(with: pm.range(at: 2))
                let loc = pm.range(at: 3).location == NSNotFound ? nil : location((t as NSString).substring(with: pm.range(at: 3)))
                guard names.first?.isUppercase == true, names.count <= 70, names.rangeOfCharacter(from: .decimalDigits) == nil,
                      let key = index.key(family: firstFamily(names), year: year) else { ok = false; break }
                parts.append("@" + key + (loc.map { ", " + $0 } ?? ""))
            }
            // only text that looks like a citation counts as one
            let looksLikeCitation = inner.range(of: #"^[A-Z][^()]*(,|\s)\s*((19|20)\d{2}[a-z]?|n\.d\.)"#, options: .regularExpression) != nil
            if looksLikeCitation { found += 1 }
            if ok, !parts.isEmpty {
                linked += 1
                s = (s as NSString).replacingCharacters(in: m.range, with: "[" + parts.joined(separator: "; ") + "]")
            }
        }
        // Ortega et al. (2023) and Ortega (2023, p. 4)
        for m in narrativeRE.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).reversed() {
            let ns = s as NSString
            found += 1
            guard let key = index.key(family: ns.substring(with: m.range(at: 1)), year: ns.substring(with: m.range(at: 2))) else { continue }
            let loc = m.range(at: 3).location == NSNotFound ? nil : location(ns.substring(with: m.range(at: 3)))
            linked += 1
            s = ns.replacingCharacters(in: m.range, with: "@" + key + (loc.map { " [" + $0 + "]" } ?? ""))
        }
        return s
    }

    // MARK: whole files

    /// The Markdown draft for a file. Throws when the file cannot be read or has no text.
    static func convert(_ url: URL, refs: [String: RefMeta]) throws -> (markdown: String, report: Report) {
        var report = Report()
        let ext = url.pathExtension.lowercased()
        let index = CiteIndex(refs: refs)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        var found = 0, linked = 0

        if ["md", "markdown", "txt", "text"].contains(ext) {
            guard var text = try? String(contentsOf: url, encoding: .utf8) else { throw ImportError.unreadable(url.lastPathComponent) }
            text = text.replacingOccurrences(of: "\r\n", with: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.empty }
            let s = Manuscript.split(text)
            let body = link(s.has ? s.body : text, index: index, found: &found, linked: &linked)
            var pairs = s.pairs
            if !pairs.contains(where: { $0.key.lowercased() == "title" }) {
                let h1 = body.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                pairs.insert(("title", h1 ?? fallbackTitle), at: 0)
            }
            report.title = pairs.first { $0.key.lowercased() == "title" }?.value ?? fallbackTitle
            report.details = pairs.map { $0.key.lowercased() }.filter { Manuscript.fieldOrder.contains($0) && $0 != "title" }
            let blocks = Manuscript.blocks(body)
            report.headings = blocks.filter { [.h1, .h2, .h3].contains($0.kind) }.count
            report.quotes = blocks.filter { $0.kind == .quote }.count
            report.lists = blocks.filter { $0.kind == .bullets || $0.kind == .numbers }.count
            report.paragraphs = blocks.filter { $0.kind == .paragraph }.count
            report.citations = found; report.linked = linked
            return (Manuscript.join(pairs, body: "\n\n" + body.trimmingCharacters(in: .newlines) + "\n"), report)
        }

        guard let attr = attributed(at: url) else { throw ImportError.unreadable(url.lastPathComponent) }
        guard !attr.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.empty }
        let paras = paragraphs(of: attr, report: &report)
        var (fields, blocks) = Self.blocks(from: paras, report: &report)
        // without a title page the first centered heading is the title
        if fields["title"] == nil {
            if case .heading(1, let t)? = blocks.first(where: { if case .pageBreak = $0 { return false }; return true }) { fields["title"] = t }
            else { fields["title"] = fallbackTitle }
        }
        // citations in running text, quotes and lists
        blocks = blocks.map { b in
            switch b {
            case .paragraph(let t): return .paragraph(link(t, index: index, found: &found, linked: &linked))
            case .quote(let t): return .quote(link(t, index: index, found: &found, linked: &linked))
            case .item(let o, let t): return .item(ordered: o, link(t, index: index, found: &found, linked: &linked))
            default: return b
            }
        }
        var pairs: [(key: String, value: String)] = []
        for k in Manuscript.fieldOrder { if let v = fields[k], !v.isEmpty { pairs.append((k, v)) } }
        report.title = fields["title"] ?? fallbackTitle
        report.details = Manuscript.fieldOrder.filter { $0 != "title" && fields[$0] != nil }
        report.citations = found; report.linked = linked
        let md = markdown(blocks, report: &report)
        return (Manuscript.join(pairs, body: "\n\n" + md), report)
    }
}

// MARK: - In the app

extension Drafts {
    /// Import button: choose one or more files.
    func importDocument() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = true
        p.allowedContentTypes = DraftImport.extensions.compactMap { UTType(filenameExtension: $0) }
        p.message = "Choose a paper started elsewhere: Word, RTF, OpenDocument, Markdown or text"
        p.prompt = "Import"
        guard p.runModal() == .OK else { return }
        importFiles(p.urls)
    }

    func importFiles(_ urls: [URL]) {
        var created: [URL] = []
        var lines: [String] = []
        for u in urls {
            let name = u.lastPathComponent
            guard DraftImport.extensions.contains(u.pathExtension.lowercased()) else {
                lines.append("\u{2022} \(name): this type of file cannot be imported."); continue
            }
            do {
                let (md, report) = try DraftImport.convert(u, refs: Library.shared.refs)
                var dest = folder.appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".md")
                var n = 1
                while FileManager.default.fileExists(atPath: dest.path) {
                    n += 1; dest = folder.appendingPathComponent(u.deletingPathExtension().lastPathComponent + " \(n).md")
                }
                try md.write(to: dest, atomically: true, encoding: .utf8)
                created.append(dest)
                lines.append((urls.count > 1 ? "\u{2022} \(name)\n" : "") + report.summary(file: name))
            } catch {
                lines.append("\u{2022} \(name): \(error)")
            }
        }
        refresh()
        if let last = created.last { selected = last }
        guard !lines.isEmpty else { return }
        let a = NSAlert()
        a.messageText = created.isEmpty ? "Nothing was imported"
            : created.count == 1 ? "Imported as a draft" : "Imported \(created.count) drafts"
        a.informativeText = lines.joined(separator: "\n\n") + (created.isEmpty ? "" : "\n\nCheck the title page fields and headings, then press Check.")
        NSApp.activate()
        a.runModal()
    }
}
