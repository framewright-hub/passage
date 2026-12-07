import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

// Markdown draft to an APA 7 student paper (PDF). Shared by macOS and iPadOS; platform types come from Platform.swift.

// MARK: - Markdown to an APA 7 student paper

enum Manuscript {
    struct Parsed { var meta: [String: String]; var body: String }

    static func parse(_ text: String) -> Parsed {
        var meta: [String: String] = [:]
        var body = text
        if text.hasPrefix("---"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            let head = text[text.index(text.startIndex, offsetBy: 3)..<end.lowerBound]
            for line in head.split(separator: "\n") {
                guard let c = line.firstIndex(of: ":") else { continue }
                let k = line[..<c].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !k.isEmpty && !v.isEmpty { meta[k] = v }
            }
            body = String(text[end.upperBound...])
        }
        return Parsed(meta: meta, body: body)
    }

    static let pageSize = CGSize(width: 612, height: 792)   // US Letter
    static let margin: CGFloat = 72                          // 1 inch
    static var font: PlatformFont { PlatformFont(name: "Times New Roman", size: 12) ?? PlatformFont(name: "Times", size: 12)! }

    static func styled(_ f: PlatformFont, traits: PlatformFontTraits) -> PlatformFont {
        Platform.font(f, adding: traits)
    }

    static func paragraph(align: NSTextAlignment = .left, first: CGFloat = 0, head: CGFloat = 0) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align; p.firstLineHeadIndent = first; p.headIndent = head
        p.lineHeightMultiple = 2.0   // double spacing throughout (APA 7, 2.21)
        return p
    }

    /// Every citation key in the text, in order of first use.
    static func citedKeys(_ text: String) -> [String] {
        let body = parse(text).body
        var keys: [String] = []
        let re = try! NSRegularExpression(pattern: #"(?<![\w.])-?@([A-Za-z0-9_:\-]+[A-Za-z0-9_])"#)
        for m in re.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            let k = (body as NSString).substring(with: m.range(at: 1))
            if !keys.contains(k) { keys.append(k) }
        }
        return keys
    }

    /// a, b, c for works with the same in-text author names and year (APA 7, 8.19), ordered by title.
    static func yearSuffixes(_ keys: [String], refs: [String: RefMeta]) -> [String: String] {
        var groups: [String: [RefMeta]] = [:]
        for k in keys { if let r = refs[k] { groups[r.authors.map(\.family).joined(separator: "|") + "#" + (r.year ?? "nd"), default: []].append(r) } }
        var out: [String: String] = [:]
        for (_, g) in groups where g.count > 1 {
            for (i, r) in g.sorted(by: { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }).enumerated() {
                out[r.key] = String(UnicodeScalar(UInt8(97 + min(i, 25))))
            }
        }
        return out
    }

    /// Resolves the citations in one line of text; returns the text with in-text citations and the keys used.
    static func resolveCitations(_ s: String, refs: [String: RefMeta], suffix: [String: String], used: inout [String], problems: inout [String]) -> String {
        var out = s
        func apaFor(_ key: String, page: String?, narrative: Bool) -> String {
            guard let r = refs[key] else {
                if !problems.contains(key) { problems.append(key) }
                return narrative ? "[\(key)?]" : "\(key)?"
            }
            if !used.contains(key) { used.append(key) }
            let year = r.year.map { $0 + (suffix[key] ?? "") } ?? (suffix[key].map { "n.d.-\($0)" })
            let c = Citation.apa(authors: r.authors.map(\.family), year: year, page: page, title: r.title, narrative: narrative)
            return narrative ? c : String(c.dropFirst().dropLast())
        }
        // parenthetical, possibly several works: [@a, p. 4; @b]
        let paren = try! NSRegularExpression(pattern: #"\[(-?@[^\]]+)\]"#)
        for m in paren.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            let inner = (out as NSString).substring(with: m.range(at: 1))
            let parts = inner.components(separatedBy: ";").compactMap { part -> String? in
                let t = part.trimmingCharacters(in: .whitespaces)
                guard let at = t.firstIndex(of: "@") else { return nil }
                let rest = t[t.index(after: at)...]
                let key = String(rest.prefix { !",; ".contains($0) })
                let loc = rest.dropFirst(key.count).trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                let page = loc.isEmpty ? nil : loc.replacingOccurrences(of: #"^(pp?\.|page)\s*"#, with: "", options: .regularExpression)
                return apaFor(key, page: page, narrative: false)
            }
            out = (out as NSString).replacingCharacters(in: m.range, with: "(" + parts.joined(separator: "; ") + ")")
        }
        // narrative: @key or @key [p. 5]
        let narr = try! NSRegularExpression(pattern: #"(?<![\w(])@([A-Za-z0-9_:\-]+[A-Za-z0-9_])(?:\s*\[(?:pp?\.\s*)?([^\]]+)\])?"#)
        for m in narr.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            let key = (out as NSString).substring(with: m.range(at: 1))
            let page = m.range(at: 2).location == NSNotFound ? nil : (out as NSString).substring(with: m.range(at: 2))
            out = (out as NSString).replacingCharacters(in: m.range, with: apaFor(key, page: page, narrative: true))
        }
        return out
    }

    /// **bold** and *italic* inside a line.
    static func inline(_ s: String, base: PlatformFont, style: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let re = try! NSRegularExpression(pattern: #"(\*\*[^*]+\*\*|\*[^*\s][^*]*\*|_[^_\s][^_]*_)"#)
        var last = s.startIndex
        let ns = s as NSString
        func add(_ t: String, _ f: PlatformFont) {
            out.append(NSAttributedString(string: t, attributes: [.font: f, .paragraphStyle: style, .foregroundColor: PlatformColor.black]))
        }
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            let r = Range(m.range, in: s)!
            add(String(s[last..<r.lowerBound]), base)
            let tok = ns.substring(with: m.range)
            if tok.hasPrefix("**") { add(String(tok.dropFirst(2).dropLast(2)), styled(base, traits: .bold)) }
            else { add(String(tok.dropFirst().dropLast()), styled(base, traits: .italic)) }
            last = r.upperBound
        }
        add(String(s[last...]), base)
        return out
    }

    static func attributed(_ text: String, refs: [String: RefMeta]) -> (NSAttributedString, [String]) {
        let parsed = parse(text)
        let suffix = yearSuffixes(citedKeys(text), refs: refs)
        var used: [String] = [], problems: [String] = []
        let out = NSMutableAttributedString()
        let f = font
        func line(_ s: String, _ font: PlatformFont, _ style: NSParagraphStyle) {
            out.append(inline(resolveCitations(s, refs: refs, suffix: suffix, used: &used, problems: &problems), base: font, style: style))
            out.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
        }

        // title page (APA 7 student paper, 2.3)
        if let title = parsed.meta["title"] {
            let center = paragraph(align: .center)
            out.append(NSAttributedString(string: "\n\n\n", attributes: [.font: f, .paragraphStyle: center]))
            line(title, styled(f, traits: .bold), center)
            out.append(NSAttributedString(string: "\n", attributes: [.font: f, .paragraphStyle: center]))
            for k in ["author", "affiliation", "course", "instructor", "date"] { if let v = parsed.meta[k] { line(v, f, center) } }
            out.append(NSAttributedString(string: "\u{0C}", attributes: [.font: f]))
        }

        // body: blank lines separate paragraphs
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: " ")
            paragraph = []
            if joined.hasPrefix("> ") || joined.hasPrefix(">") {
                line(joined.replacingOccurrences(of: #"(^|\s)>\s?"#, with: "$1", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces), f, Manuscript.paragraph(first: 36, head: 36))
            } else {
                line(joined, f, Manuscript.paragraph(first: 36))
            }
        }
        for raw in parsed.body.components(separatedBy: .newlines) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            if t.hasPrefix("#") {
                flush()
                let level = t.prefix { $0 == "#" }.count
                let h = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                // APA headings: 1 centered bold, 2 flush left bold, 3 flush left bold italic
                switch level {
                case 1: line(h, styled(f, traits: .bold), Manuscript.paragraph(align: .center))
                case 2: line(h, styled(f, traits: .bold), Manuscript.paragraph())
                default: line(h, styled(f, traits: [.bold, .italic]), Manuscript.paragraph())
                }
                continue
            }
            if t.range(of: #"^([-*+]|\d+\.)\s+"#, options: .regularExpression) != nil {
                flush()
                let bullet = t.hasPrefix("-") || t.hasPrefix("*") || t.hasPrefix("+") ? "\u{2022}\t" : String(t.prefix { $0 != " " }) + "\t"
                let item = t.replacingOccurrences(of: #"^([-*+]|\d+\.)\s+"#, with: "", options: .regularExpression)
                let p = NSMutableParagraphStyle(); p.lineHeightMultiple = 2; p.firstLineHeadIndent = 36; p.headIndent = 54
                p.tabStops = [NSTextTab(textAlignment: .left, location: 54)]
                line(bullet + item, f, p)
                continue
            }
            if t == "\\newpage" || t == "<!-- pagebreak -->" { flush(); out.append(NSAttributedString(string: "\u{0C}", attributes: [.font: f])); continue }
            paragraph.append(t)
        }
        flush()

        // reference list (APA 7, 2.12): new page, centered bold label, hanging indent, alphabetical
        if !used.isEmpty {
            out.append(NSAttributedString(string: "\u{0C}", attributes: [.font: f]))
            line("References", styled(f, traits: .bold), Manuscript.paragraph(align: .center))
            func sortKey(_ r: RefMeta) -> String {
                (r.authors.first?.family ?? r.title).lowercased() + " " + (r.year ?? "0000") + (suffix[r.key] ?? "") + " " + r.title.lowercased()
            }
            let hanging = Manuscript.paragraph(first: 0, head: 36)
            for r in used.compactMap({ refs[$0] }).sorted(by: { sortKey($0) < sortKey($1) }) {
                for (t, italic) in References.entry(r, yearSuffix: suffix[r.key] ?? "") {
                    out.append(NSAttributedString(string: t, attributes: [.font: italic ? styled(f, traits: .italic) : f,
                                                                       .paragraphStyle: hanging, .foregroundColor: PlatformColor.black]))
                }
                out.append(NSAttributedString(string: "\n", attributes: [.font: f, .paragraphStyle: hanging]))
            }
        }
        return (out, problems)
    }

    /// Lays the paper out on US Letter pages with 1 inch margins and a page number top right.
    static func renderPDF(_ text: String, refs: [String: RefMeta]) -> (data: Data, problems: [String]) {
        let (attr, problems) = attributed(text, refs: refs)
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let bodySize = CGSize(width: pageSize.width - 2 * margin, height: pageSize.height - 2 * margin)
        var containers: [NSTextContainer] = []
        repeat {
            let c = NSTextContainer(size: bodySize)
            c.lineFragmentPadding = 0
            layout.addTextContainer(c); containers.append(c)
            layout.ensureLayout(for: c)
        } while NSMaxRange(layout.glyphRange(for: containers.last!)) < layout.numberOfGlyphs && containers.count < 500

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return (Data(), problems) }
        for (i, c) in containers.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pageSize.height); ctx.scaleBy(x: 1, y: -1)
            Platform.drawing(in: ctx) {
                let range = layout.glyphRange(for: c)
                layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: margin, y: margin))
                let num = NSAttributedString(string: "\(i + 1)", attributes: [.font: font, .foregroundColor: PlatformColor.black])
                num.draw(at: CGPoint(x: pageSize.width - margin - num.size().width, y: margin / 2))
            }
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return (data as Data, problems)
    }
}

