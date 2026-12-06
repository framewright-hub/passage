import Foundation

/// LaTeX for students who write in Overleaf or a local TeX editor: a BibTeX file from the reference data Passage
/// has (Zotero, .bib files, Find Online), and a draft as an APA 7 student paper (apa7 class, biblatex-apa, biber).
/// Overleaf's free plan cannot sync with Zotero or Git, but it opens a zip: main.tex and references.bib.
enum Latex {
    // MARK: BibTeX

    /// One entry, in fields both BibTeX and biblatex read (biblatex takes journal and year as aliases). Titles keep the capitalisation they have, as in Passage's own APA output.
    static func bibEntry(_ r: RefMeta) -> String {
        let type: String
        var fields: [(String, String)] = []
        func person(_ p: RefMeta.Person) -> String {
            p.given.isEmpty ? "{\(escape(p.family))}" : "\(escape(p.family)), \(escape(p.given))"
        }
        if !r.authors.isEmpty { fields.append(("author", r.authors.map(person).joined(separator: " and "))) }
        if !r.editors.isEmpty { fields.append(("editor", r.editors.map(person).joined(separator: " and "))) }
        fields.append(("title", "{" + escape(r.title) + "}"))
        switch r.type {
        case "article":
            type = "article"
            if let c = r.container { fields.append(("journal", escape(c))) }
        case "book": type = "book"
        case "chapter":
            type = "incollection"
            if let c = r.container { fields.append(("booktitle", "{" + escape(c) + "}")) }
        case "report":
            type = "techreport"
            if let p = r.publisher { fields.append(("institution", escape(p))) }
        case "thesis":
            type = "phdthesis"
            if let p = r.publisher { fields.append(("school", escape(p))) }
        case "web": type = "online"
        default: type = "misc"
        }
        if let y = r.year { fields.append(("year", escape(y))) }
        if let v = r.volume { fields.append(("volume", escape(v))) }
        if let i = r.issue { fields.append(("number", escape(i))) }
        if let p = r.pages {
            fields.append(("pages", escape(p).replacingOccurrences(of: "\u{2013}", with: "--").replacingOccurrences(of: #"(?<!-)-(?!-)"#, with: "--", options: .regularExpression)))
        }
        if let p = r.publisher, !["report", "thesis"].contains(r.type) { fields.append(("publisher", escape(p))) }
        if let e = r.edition, !e.isEmpty, e != "1" { fields.append(("edition", escape(e))) }
        // DOI and URL are verbatim fields (no escaping), so they may not hold what would end the field or start a command
        if let d = Crossref.bareDOI(r.doi) { fields.append(("doi", verbatim(d))) }
        else if let u = r.url, !u.isEmpty { fields.append(("url", verbatim(u))) }
        let filled = fields.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty && $0.1 != "{}" }
        return "@\(type){\(bibKey(r.key)),\n" + filled.map { "  \($0.0) = {\($0.1)}" }.joined(separator: ",\n") + "\n}\n"
    }

    /// A .bib file for these keys (all references when nil), sorted by key. References known only by the name and
    /// year read from the PDF are left out, with a comment, because their entries would be wrong.
    static func bibFile(_ refs: [String: RefMeta], keys: [String]? = nil) -> String {
        let chosen = (keys ?? Array(refs.keys)).compactMap { refs[$0] }
        let full = chosen.filter { $0.source != "index" }.sorted { $0.key < $1.key }
        let partial = chosen.filter { $0.source == "index" }.map(\.key).sorted()
        var out = "% References exported by Passage: Find and Cite (\(full.count) entries).\n"
        if !partial.isEmpty {
            out += "% Left out, only the name and year from the PDF are known: \(partial.joined(separator: ", ")).\n"
            out += "% Add them to Zotero or a .bib file, or use Find Online in Passage.\n"
        }
        return out + "\n" + full.map(bibEntry).joined(separator: "\n")
    }

    /// BibTeX keys cannot hold spaces, commas or braces; a backslash, tilde, dollar, ampersand or caret would be read as LaTeX.
    static func bibKey(_ k: String) -> String { k.replacingOccurrences(of: #"[\s,{}%#"\\~$&^]"#, with: "", options: .regularExpression) }

    /// For verbatim fields: braces, backslashes and white space removed.
    static func verbatim(_ s: String) -> String { s.replacingOccurrences(of: #"[{}\\\s]"#, with: "", options: .regularExpression) }

    // MARK: escaping

    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "\\": out += "\\textbackslash{}"
            case "&", "%", "$", "#", "_", "{", "}": out += "\\" + String(ch)
            case "~": out += "\\textasciitilde{}"
            case "^": out += "\\textasciicircum{}"
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: the draft

    /// The draft as main.tex. Pandoc citations become biblatex commands: [@a, p. 5] is \parencite[5]{a},
    /// [@a; @b] is \parencites{a}{b}, [-@a] is \parencite*{a}, @a [p. 5] is \textcite[5]{a}.
    static func document(_ text: String) -> String {
        let p = Manuscript.parse(text)
        var head = [
            "% Exported by Passage: Find and Cite. Compile with pdfLaTeX or LuaLaTeX and Biber (Overleaf does this by default).",
            "\\documentclass[stu,12pt,donotrepeattitle,floatsintext]{apa7}",
            "\\usepackage[american]{babel}",
            "\\usepackage{csquotes}",
            "\\usepackage[style=apa,backend=biber]{biblatex}",
            "\\addbibresource{references.bib}",
            "",
        ]
        let title = p.meta["title"] ?? "Untitled"
        head.append("\\title{\(inline(title))}")
        head.append("\\shorttitle{\(inline(String(title.uppercased().prefix(50))))}")
        head.append("\\authorsnames{\(inline(p.meta["author"] ?? ""))}")
        head.append("\\authorsaffiliations{{\(inline(p.meta["affiliation"] ?? ""))}}")
        if let c = p.meta["course"] { head.append("\\course{\(inline(c))}") }
        if let i = p.meta["instructor"] { head.append("\\professor{\(inline(i))}") }
        if let d = p.meta["date"] { head.append("\\duedate{\(inline(d))}") }
        head += ["", "\\begin{document}", "\\maketitle", ""]
        return head.joined(separator: "\n") + body(p.body) + "\n\\printbibliography\n\n\\end{document}\n"
    }

    /// Headings, paragraphs, lists, block quotes and page breaks.
    static func body(_ md: String) -> String {
        var out: [String] = []
        var para: [String] = []
        var list: (ordered: Bool, items: [String])?
        func flushPara() {
            guard !para.isEmpty else { return }
            let quote = para.allSatisfy { $0.hasPrefix(">") }
            let text = para.map { quote ? String($0.dropFirst()).trimmingCharacters(in: .whitespaces) : $0 }.joined(separator: " ")
            out.append(quote ? "\\begin{quote}\n\(inline(text))\n\\end{quote}" : inline(text))
            out.append("")
            para = []
        }
        func flushList() {
            guard let l = list else { return }
            let env = l.ordered ? "enumerate" : "itemize"
            out.append("\\begin{\(env)}\n" + l.items.map { "  \\item " + inline($0) }.joined(separator: "\n") + "\n\\end{\(env)}")
            out.append("")
            list = nil
        }
        for raw in md.components(separatedBy: .newlines) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flushPara(); flushList(); continue }
            if t.hasPrefix("#") {
                flushPara(); flushList()
                let level = t.prefix { $0 == "#" }.count
                let h = inline(t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                out.append(["\\section{", "\\subsection{", "\\subsubsection{", "\\paragraph{", "\\subparagraph{"][min(level, 5) - 1] + h + "}")
                out.append("")
                continue
            }
            if let m = t.range(of: #"^([-*+]|\d+\.)\s+"#, options: .regularExpression) {
                flushPara()
                let ordered = t.first?.isNumber == true
                if list == nil || list!.ordered != ordered { flushList(); list = (ordered, []) }
                list!.items.append(String(t[m.upperBound...]))
                continue
            }
            flushList()
            if t == "\\newpage" || t == "<!-- pagebreak -->" { flushPara(); out.append("\\newpage"); out.append(""); continue }
            para.append(t)
        }
        flushPara(); flushList()
        return out.joined(separator: "\n")
    }

    /// One line: citations, **bold**, *italic*, "quotes", the rest escaped.
    static func inline(_ s: String) -> String {
        var tokens: [String] = []
        func hold(_ latex: String) -> String { tokens.append(latex); return "\u{E000}\(tokens.count - 1)\u{E001}" }
        // the two private-use characters mark held tokens; pasted text that happens to contain them must not be read as one
        var t = s.replacingOccurrences(of: "\u{E000}", with: "").replacingOccurrences(of: "\u{E001}", with: "")
        // parenthetical citations, several works possible
        let paren = try! NSRegularExpression(pattern: #"\[(-?@[^\]]+)\]"#)
        for m in paren.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
            let inner = (t as NSString).substring(with: m.range(at: 1))
            let parts: [(key: String, loc: String?, suppress: Bool)] = inner.components(separatedBy: ";").compactMap { part in
                let p = part.trimmingCharacters(in: .whitespaces)
                guard let at = p.firstIndex(of: "@") else { return nil }
                let rest = p[p.index(after: at)...]
                let key = String(rest.prefix { !",; ".contains($0) })
                let loc = rest.dropFirst(key.count).trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                return (key, loc.isEmpty ? nil : loc, p.hasPrefix("-"))
            }
            guard !parts.isEmpty else { continue }
            let cmd: String
            if parts.count == 1 {
                let c = parts[0]
                cmd = "\\parencite" + (c.suppress ? "*" : "") + (c.loc.map { "[\(locator($0))]" } ?? "") + "{\(bibKey(c.key))}"
            } else {
                cmd = "\\parencites" + parts.map { ($0.loc.map { "[\(locator($0))]" } ?? "") + "{\(bibKey($0.key))}" }.joined()
            }
            t = (t as NSString).replacingCharacters(in: m.range, with: hold(cmd))
        }
        // narrative citations: @key or @key [p. 5]
        let narr = try! NSRegularExpression(pattern: #"(?<![\w(])@([A-Za-z0-9_:\-]+[A-Za-z0-9_])(?:\s*\[([^\]]+)\])?"#)
        for m in narr.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
            let key = (t as NSString).substring(with: m.range(at: 1))
            let loc = m.range(at: 2).location == NSNotFound ? nil : (t as NSString).substring(with: m.range(at: 2))
            t = (t as NSString).replacingCharacters(in: m.range, with: hold("\\textcite" + (loc.map { "[\(locator($0))]" } ?? "") + "{\(bibKey(key))}"))
        }
        // emphasis and quotes; their contents are escaped on their own
        let marks: [(String, (String) -> String)] = [
            (#"\*\*([^*]+)\*\*"#, { "\\textbf{\($0)}" }),
            (#"\*([^*\s][^*]*)\*"#, { "\\emph{\($0)}" }),
            (#"(?<![\w])_([^_\s][^_]*)_(?![\w])"#, { "\\emph{\($0)}" }),
            (#""([^"]+)""#, { "\\enquote{\($0)}" }),
            (#"\x{201C}([^\x{201D}]+)\x{201D}"#, { "\\enquote{\($0)}" }),
        ]
        for (pattern, wrap) in marks {
            let re = try! NSRegularExpression(pattern: pattern)
            for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
                let inner = (t as NSString).substring(with: m.range(at: 1))
                t = (t as NSString).replacingCharacters(in: m.range, with: hold(wrap(escapeKeeping(inner))))
            }
        }
        var out = escapeKeeping(t)
        // tokens can hold other tokens (a citation inside bold), so resolve until none is left
        while let r = out.range(of: #"\x{E000}(\d+)\x{E001}"#, options: .regularExpression) {
            let n = Int(out[r].dropFirst().dropLast()) ?? -1
            out.replaceSubrange(r, with: tokens.indices.contains(n) ? tokens[n] : "")
        }
        return out
    }

    /// Escapes text but leaves held tokens alone.
    private static func escapeKeeping(_ s: String) -> String {
        var out = "", buf = ""
        var inToken = false
        for ch in s {
            if ch == "\u{E000}" { out += escape(buf); buf = ""; inToken = true; out.append(ch); continue }
            if ch == "\u{E001}" { inToken = false; out.append(ch); continue }
            if inToken { out.append(ch) } else { buf.append(ch) }
        }
        return out + escape(buf)
    }

    /// "p. 5", "pp. 5-7", "5" become 5 and 5--7 (biblatex-apa adds p. or pp. itself); other locators stay as written.
    static func locator(_ loc: String) -> String {
        let bare = loc.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^(pp?\.|pages?)\s*"#, with: "", options: .regularExpression)
        if bare.range(of: #"^[0-9ivxlcdmIVXLCDM]+(\s*[-\x{2013}]+\s*[0-9ivxlcdmIVXLCDM]+)?$"#, options: .regularExpression) != nil {
            return bare.replacingOccurrences(of: #"\s*[-\x{2013}]+\s*"#, with: "--", options: .regularExpression)
        }
        return escape(loc)
    }

    // MARK: the project

    /// main.tex and references.bib with the works the draft cites, in a new folder.
    static func writeProject(_ text: String, refs: [String: RefMeta], to dir: URL) throws -> (missing: [String], partial: [String]) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let keys = Manuscript.citedKeys(text)
        try document(text).write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        try bibFile(refs, keys: keys).write(to: dir.appendingPathComponent("references.bib"), atomically: true, encoding: .utf8)
        return (keys.filter { refs[$0] == nil }, keys.filter { refs[$0]?.source == "index" })
    }

    /// The folder as a zip, the way Finder's Compress makes it (Overleaf: New Project, Upload Project).
    static func zip(_ dir: URL, to dest: URL) throws {
        var err: NSError?
        var thrown: Error?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: .forUploading, error: &err) { zipURL in
            do {
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: zipURL, to: dest)
            } catch { thrown = error }
        }
        if let e = err ?? thrown { throw e }
    }
}
