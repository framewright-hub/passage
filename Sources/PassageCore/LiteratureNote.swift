import Foundation

/// A literature note for Obsidian or any folder of Markdown files: one file per paper, named after its citation key.
///
/// The note has three parts. The front matter holds the paper's details as properties Obsidian can sort and query.
/// Between the passage:start and passage:end markers Passage writes the reference, links back to Passage and Zotero,
/// the reading status, the matrix row and every highlight with its page. Below the end marker is the student's own
/// space. When the note is updated, Passage replaces only its own properties and the text between the markers;
/// everything else in the file stays as the student left it. A file without the markers is never written over.
enum LiteratureNote {
    struct Highlight {
        var kind: String            // highlight, comment
        var text: String
        var comment: String?
        var pageLabel: String?
        var pageIndex: Int?
    }

    struct Input {
        var citekey: String
        var title: String
        var authors: [String]
        var year: String?
        var doi: String?
        var journal: String?
        /// the APA 7 reference as runs of (text, italic); nil when only name and year are known
        var reference: [(String, Bool)]?
        var zoteroKey: String?
        var status = "none"         // none, toRead, reading, done
        var due: Date?
        var sample = "", method = "", findings = ""
        var highlights: [Highlight] = []
    }

    static let startMarker = "<!-- passage:start"
    static let endMarker = "<!-- passage:end -->"
    static let managedKeys = ["title", "authors", "year", "citekey", "doi", "journal", "reading-status", "due", "passage", "zotero"]

    static func fileName(_ citekey: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.newlines).union(.controlCharacters)
        let s = citekey.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return (s.isEmpty ? "untitled" : s) + ".md"
    }

    // MARK: writing

    /// A new note: properties, Passage's part, and an empty place for the student's own notes.
    static func create(_ n: Input) -> String {
        frontMatter(properties(n) + ["tags:", "  - literature-note"]) + "\n" + block(n) + "\n\n## My notes\n\n"
    }

    /// The note brought up to date, or nil when the file was not made by Passage (it is then left alone).
    static func update(_ existing: String, with n: Input) -> String? {
        let (fm, body) = splitFrontMatter(existing)
        guard let start = body.range(of: startMarker), let end = body.range(of: endMarker, range: start.upperBound..<body.endIndex) else { return nil }
        // keep the student's own properties, replace Passage's
        var kept: [String] = []
        var skipping = false
        for line in fm ?? [] {
            let isKeyLine = !line.hasPrefix(" ") && !line.hasPrefix("-") && line.contains(":")
            if isKeyLine {
                let key = String(line[..<line.firstIndex(of: ":")!]).trimmingCharacters(in: .whitespaces)
                skipping = managedKeys.contains(key)
            }
            if !skipping { kept.append(line) }
        }
        let lineStart = body[..<start.lowerBound].lastIndex(of: "\n").map { body.index(after: $0) } ?? body.startIndex
        let newBody = String(body[..<lineStart]) + block(n) + String(body[end.upperBound...])
        return frontMatter(properties(n) + kept) + newBody
    }

    static func properties(_ n: Input) -> [String] {
        var p = ["title: " + yaml(n.title)]
        if !n.authors.isEmpty { p.append("authors:"); p += n.authors.map { "  - " + yaml($0) } }
        if let y = n.year, !y.isEmpty { p.append("year: " + yaml(y)) }
        p.append("citekey: " + yaml(n.citekey))
        if let d = n.doi, !d.isEmpty { p.append("doi: " + yaml(d)) }
        if let j = n.journal, !j.isEmpty { p.append("journal: " + yaml(j)) }
        if n.status != "none" { p.append("reading-status: " + yaml(statusName(n.status).lowercased())) }
        if let due = n.due, n.status != "done" { p.append("due: " + PassageLink.dayString(due)) }
        p.append("passage: " + yaml(PassageLink.open(key: n.citekey).absoluteString))
        if let z = n.zoteroKey, !z.isEmpty { p.append("zotero: " + yaml("zotero://open-pdf/library/items/\(z)")) }
        return p
    }

    /// Passage's part of the note, markers included.
    static func block(_ n: Input) -> String {
        var out = [startMarker + ": Passage writes this part and replaces it when the note is updated. Write your own notes below the end marker. -->"]
        out.append("# " + oneLine(n.title))
        out.append("")
        if let ref = n.reference { out.append(markdown(ref)) }
        else { out.append(([n.authors.joined(separator: ", "), n.year.map { "(\($0))" }].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " ")) }
        out.append("")
        var links = ["[Open in Passage](\(PassageLink.open(key: n.citekey).absoluteString))"]
        if let z = n.zoteroKey, !z.isEmpty { links.append("[Open in Zotero](zotero://open-pdf/library/items/\(z))") }
        out.append(links.joined(separator: " \u{00B7} "))
        if n.status != "none" {
            var s = "**Reading:** " + statusName(n.status)
            if let due = n.due, n.status != "done" { s += ", due " + PassageLink.dayString(due) }
            out += ["", s]
        }
        let matrix = [("Sample", n.sample), ("Method", n.method), ("Findings", n.findings)].filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !matrix.isEmpty {
            out += ["", "## Literature matrix", ""]
            out += matrix.map { "- **\($0.0):** " + oneLine($0.1) }
        }
        if !n.highlights.isEmpty {
            out += ["", "## Highlights"]
            for h in n.highlights {
                out.append("")
                let page = h.pageLabel ?? h.pageIndex.map { String($0 + 1) }
                var where_ = [String]()
                if let page { where_.append("[p. \(page)](\(PassageLink.open(key: n.citekey, page: page).absoluteString))") }
                if let z = n.zoteroKey, !z.isEmpty, let i = h.pageIndex { where_.append("[Zotero](zotero://open-pdf/library/items/\(z)?page=\(i + 1))") }
                if h.kind == "comment" {
                    out.append("**Note" + (page.map { " on p. \($0)" } ?? "") + ":** " + oneLine(h.text))
                    if !where_.isEmpty { out.append(where_.joined(separator: " \u{00B7} ")) }
                } else {
                    out += quoteLines(h.text)
                    if !where_.isEmpty { out += [">", "> " + where_.joined(separator: " \u{00B7} ")] }
                    if let c = h.comment?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { out += ["", "**Comment:** " + oneLine(c)] }
                }
            }
        }
        out += ["", endMarker]
        return out.joined(separator: "\n")
    }

    // MARK: helpers

    static func statusName(_ s: String) -> String {
        switch s { case "toRead": return "To read"; case "reading": return "Reading"; case "done": return "Done"; default: return "Not planned" }
    }

    /// Runs of (text, italic) as Markdown; spaces stay outside the asterisks, or Markdown would not see the italics.
    static func markdown(_ runs: [(String, Bool)]) -> String {
        runs.map { text, italic in
            guard italic else { return text }
            let core = text.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { return text }
            let lead = String(text.prefix { $0 == " " }), trail = String(text.reversed().prefix { $0 == " " })
            return lead + "*" + core + "*" + trail
        }.joined().trimmingCharacters(in: .whitespaces)
    }

    static func quoteLines(_ s: String) -> [String] {
        plain(s).trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).map { "> " + $0 }
    }

    static func oneLine(_ s: String) -> String {
        plain(s).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Text from a paper (a title, a highlight, a comment) with HTML comments opened up, so it can never be read
    /// as the marker that ends Passage's part of the note.
    static func plain(_ s: String) -> String { s.replacingOccurrences(of: "<!--", with: "<! --") }

    /// A YAML string in double quotes, safe for any title.
    static func yaml(_ s: String) -> String {
        "\"" + oneLine(s).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func frontMatter(_ lines: [String]) -> String { "---\n" + lines.joined(separator: "\n") + "\n---\n" }

    /// The front matter lines (without the --- lines) and the rest of the file.
    static func splitFrontMatter(_ s: String) -> ([String]?, String) {
        guard s.hasPrefix("---\n") || s.hasPrefix("---\r\n") else { return (nil, s) }
        let lines = s.components(separatedBy: "\n")
        guard let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return (nil, s) }
        let fm = Array(lines[1..<close]).map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        return (fm, lines[(close + 1)...].joined(separator: "\n"))
    }

    /// The citation key a Passage note was written for, or nil for any other Markdown file.
    static func citekey(ofNote s: String) -> String? {
        guard s.contains(startMarker), let fm = splitFrontMatter(s).0,
              let line = fm.first(where: { $0.hasPrefix("citekey:") }) else { return nil }
        var v = line.dropFirst("citekey:".count).trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 {
            v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        return v.isEmpty ? nil : v
    }

    /// Text for the search index: Passage's own part is left out, so a vault that is also the notes folder does
    /// not list every highlight twice. The student's own writing in the note is still found.
    static func withoutPassageBlock(_ s: String) -> String {
        guard let start = s.range(of: startMarker), let end = s.range(of: endMarker, range: start.upperBound..<s.endIndex) else { return s }
        return String(s[..<start.lowerBound]) + String(s[end.upperBound...])
    }
}
