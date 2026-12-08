import Foundation

/// Checks a draft before it is handed in: every citation resolves, every reference is complete,
/// every direct quotation is word for word in the cited source and on the cited page.
struct CheckItem: Identifiable, Hashable {
    enum Level: Int { case ok, warning, error }
    var id = UUID()
    var level: Level
    var title: String
    var detail: String
    /// A piece of the draft this finding is about, so a click can take the writer to it.
    var anchor: String? = nil
}

enum Checker {
    struct Quote { var text: String; var key: String; var page: String?; var anchor: String }

    /// “quoted text” [@key, p. 5] and block quotes > text [@key, p. 5]
    static func quotes(in text: String) -> [Quote] {
        let body = Manuscript.parse(text).body
        var out: [Quote] = []
        let inline = try! NSRegularExpression(pattern: #"[“"]([^”"]{8,})[”"][^\[\n]{0,40}\[-?@([A-Za-z0-9_:\-]+)([^\]]*)\]"#)
        for m in inline.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            let ns = body as NSString
            let text = ns.substring(with: m.range(at: 1))
            out.append(Quote(text: text, key: ns.substring(with: m.range(at: 2)),
                             page: page(ns.substring(with: m.range(at: 3))), anchor: anchor(text)))
        }
        // block quotes: consecutive lines starting with >
        var block: [String] = []
        func flush() {
            let first = block.first ?? ""
            defer { block = [] }
            let joined = block.joined(separator: " ")
            guard let r = joined.range(of: #"\[-?@([A-Za-z0-9_:\-]+)([^\]]*)\]\s*$"#, options: .regularExpression) else { return }
            let cite = String(joined[r])
            let key = cite.replacingOccurrences(of: #"^\[-?@([A-Za-z0-9_:\-]+).*$"#, with: "$1", options: .regularExpression)
            let rest = cite.replacingOccurrences(of: #"^\[-?@[A-Za-z0-9_:\-]+"#, with: "", options: .regularExpression).dropLast()
            out.append(Quote(text: String(joined[..<r.lowerBound]), key: key, page: page(String(rest)), anchor: anchor(first)))
        }
        for line in body.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") { block.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces)) } else if !block.isEmpty { flush() }
        }
        if !block.isEmpty { flush() }
        return out
    }

    /// The start of a quotation as it is written in the draft: its first line, at most 50 characters.
    static func anchor(_ text: String) -> String {
        String((text.components(separatedBy: .newlines).first ?? text).trimmingCharacters(in: .whitespaces).prefix(50))
    }

    static func page(_ locator: String) -> String? {
        let t = locator.trimmingCharacters(in: CharacterSet(charactersIn: ", ]"))
            .replacingOccurrences(of: #"^(pp?\.|page)\s*"#, with: "", options: .regularExpression)
        return t.isEmpty ? nil : t
    }

    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: #"(\p{L})-\s+(\p{L})"#, with: "$1$2", options: .regularExpression)
        return folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ")
    }

    /// Runs all checks. `passagesFor` returns the stored passages of a cited work (nil when it has no PDF in the index).
    static func run(text: String, refs: [String: RefMeta], passagesFor: (String) -> [Hit]?) -> [CheckItem] {
        var items: [CheckItem] = []
        let keys = Manuscript.citedKeys(text)
        if keys.isEmpty { items.append(.init(level: .warning, title: "No citations", detail: "The draft cites nothing yet.")) }

        for k in keys where refs[k] == nil {
            items.append(.init(level: .error, title: "Unknown citation @\(k)", detail: "No work in your library or .bib files has this key.", anchor: "@" + k))
        }
        for k in keys {
            guard let r = refs[k] else { continue }
            let g = References.gaps(r)
            if !g.isEmpty {
                items.append(.init(level: .warning, title: "Incomplete reference: \(r.authors.first?.family ?? r.title) (\(r.year ?? "n.d."))",
                                   detail: "Missing: " + g.joined(separator: ", ") + ". Find Online on the paper (All Documents) looks the details up at Crossref.", anchor: "@" + k))
            }
        }

        for q in quotes(in: text) {
            let label = "\u{201C}\(q.text.prefix(60))\(q.text.count > 60 ? "…" : "")\u{201D}"
            if q.page == nil {
                items.append(.init(level: .error, title: "Quote without a page number", detail: "\(label) needs a page (APA 7, 8.25).", anchor: q.anchor))
            }
            guard refs[q.key] != nil, let passages = passagesFor(q.key), !passages.isEmpty else {
                if refs[q.key] != nil {
                    items.append(.init(level: .warning, title: "Quote not checked", detail: "\(label): the cited work has no PDF in your library.", anchor: q.anchor))
                }
                continue
            }
            let needle = normalize(q.text)
            // pages joined so that a quote crossing two passages is still found
            var byPage: [(String, String)] = []
            for h in passages where h.kind == "text" {
                let p = h.pageLabel ?? "?"
                if let i = byPage.lastIndex(where: { $0.0 == p }) { byPage[i].1 += " " + normalize(h.text) }
                else { byPage.append((p, normalize(h.text))) }
            }
            let joined = byPage.map(\.1).joined(separator: " ")
            if let hit = byPage.first(where: { $0.1.contains(needle) }) ?? (joined.contains(needle) ? byPage.first(where: { $0.1.contains(String(needle.prefix(40))) }) : nil) {
                if let p = q.page, !pageMatches(p, hit.0) {
                    items.append(.init(level: .error, title: "Wrong page for a quote", detail: "\(label) is on page \(hit.0), the citation says \(p).", anchor: q.anchor))
                } else {
                    items.append(.init(level: .ok, title: "Quote verified", detail: "\(label) matches the source word for word, page \(hit.0).", anchor: q.anchor))
                }
            } else {
                let words = needle.split(separator: " ")
                let start = words.prefix(6).joined(separator: " ")
                let near = byPage.first { $0.1.contains(start) }
                items.append(.init(level: .error, title: "Quote differs from the source",
                                   detail: "\(label) was not found word for word" + (near.map { "; it starts like text on page \($0.0)" } ?? "") + ".", anchor: q.anchor))
            }
        }
        // every citation with a page, also paraphrases: does that page exist in the cited PDF?
        let quoted = Set(quotes(in: text).compactMap { q in q.page.map { q.key + "|" + $0 } })
        var seenPages = Set<String>()
        for c in pagedCitations(in: text) where !quoted.contains(c.key + "|" + c.page) && seenPages.insert(c.key + "|" + c.page).inserted {
            guard refs[c.key] != nil, let passages = passagesFor(c.key), !passages.isEmpty else { continue }
            if let problem = pageProblem(c.page, labels: passages.compactMap(\.pageLabel)) {
                items.append(.init(level: problem.sure ? .error : .warning,
                                   title: problem.sure ? "Page \(c.page) does not exist" : "Check the page",
                                   detail: "@\(c.key), p. \(c.page): " + problem.text, anchor: "@" + c.key))
            }
        }

        if !items.contains(where: { $0.level != .ok }) {
            items.insert(.init(level: .ok, title: "Ready to hand in", detail: "\(keys.count) works cited, all references complete, all quotes match."), at: 0)
        }
        return items.sorted { $0.level.rawValue > $1.level.rawValue }
    }

    /// Citations with a page, quoted or not: [@key, p. 9], [see @a, pp. 3-4; @b, p. 7].
    static func pagedCitations(in text: String) -> [(key: String, page: String)] {
        let body = Manuscript.parse(text).body
        let rx = try! NSRegularExpression(pattern: #"@([A-Za-z0-9_:\-]+)\s*,\s*((?:pp?\.|page)\s*[0-9ivxlcIVXLC]+(?:\s*[-\u2013]\s*[0-9ivxlcIVXLC]+)?)"#)
        let ns = body as NSString
        return rx.matches(in: body, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            page(ns.substring(with: m.range(at: 2))).map { (ns.substring(with: m.range(at: 1)), $0) }
        }
    }

    /// Whether a cited page can be in the PDF, judged by the page labels its passages carry. Labels are often the
    /// journal's page numbers (245 to 262), so only numbers are compared: outside a range that starts at 1 the page
    /// surely does not exist; outside a range that starts later it may be a numbering difference, so only a warning.
    static func pageProblem(_ cited: String, labels: [String]) -> (sure: Bool, text: String)? {
        let nums = labels.compactMap { Int($0) }
        guard nums.count == labels.count, let lo = nums.min(), let hi = nums.max() else { return nil }
        let parts = cited.replacingOccurrences(of: "\u{2013}", with: "-").split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, parts.contains(where: { $0 < lo || $0 > hi }) else { return nil }
        let span = lo == hi ? "page \(lo)" : "pages \(lo) to \(hi)"
        return lo == 1 ? (true, "the PDF has \(span).") : (false, "the PDF is numbered \(span). Check the page in the published version.")
    }

    /// "12" matches page 12; "12–13" matches 12 or 13.
    static func pageMatches(_ cited: String, _ found: String) -> Bool {
        let parts = cited.replacingOccurrences(of: "\u{2013}", with: "-").split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), let f = Int(found) { return (a...max(a, b)).contains(f) }
        return parts.contains(found)
    }
}

