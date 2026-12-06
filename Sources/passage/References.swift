import Foundation
import AppKit

/// Full bibliographic data for one work, enough for an APA 7 reference list entry.
struct RefMeta: Codable, Hashable {
    struct Person: Codable, Hashable { var family: String; var given: String = "" }
    var key: String
    var type: String = "article"          // article, book, chapter, report, thesis, web, other
    var authors: [Person] = []
    var editors: [Person] = []
    var year: String?
    var title: String = ""
    var container: String?                // journal or book title
    var volume: String?
    var issue: String?
    var pages: String?
    var publisher: String?
    var edition: String?
    var doi: String?
    var url: String?
    var source: String = ""               // zotero, bibtex, index
}

enum References {
    // MARK: reading

    /// Every regular Zotero item, with or without a PDF, keyed by citation key.
    static func fromZotero(dataDir: URL) -> [String: RefMeta] {
        let src = dataDir.appendingPathComponent("zotero.sqlite")
        guard FileManager.default.fileExists(atPath: src.path) else { return [:] }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("passage-zref-\(UUID().uuidString).sqlite")
        guard (try? FileManager.default.copyItem(at: src, to: tmp)) != nil else { return [:] }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let db = try? DB(path: tmp.path, readOnly: true) else { return [:] }
        let bbt = Zotero.betterBibTeXKeys(dataDir: dataDir)
        guard let items = try? db.prepare("""
            SELECT i.itemID, t.typeName FROM items i JOIN itemTypes t ON t.itemTypeID = i.itemTypeID
            WHERE t.typeName NOT IN ('attachment','note','annotation')
              AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
            """),
              let fieldsQ = try? db.prepare("""
            SELECT f.fieldName, v.value FROM itemData d JOIN fields f ON f.fieldID = d.fieldID
            JOIN itemDataValues v ON v.valueID = d.valueID WHERE d.itemID = ?
            """),
              let creatorsQ = try? db.prepare("""
            SELECT c.lastName, c.firstName, ct.creatorType FROM itemCreators ic JOIN creators c ON c.creatorID = ic.creatorID
            JOIN creatorTypes ct ON ct.creatorTypeID = ic.creatorTypeID WHERE ic.itemID = ? ORDER BY ic.orderIndex
            """) else { return [:] }
        var out: [String: RefMeta] = [:]
        while items.step() {
            let id = items.int(0)
            var f: [String: String] = [:]
            fieldsQ.bind(1, id)
            while fieldsQ.step() { if let n = fieldsQ.string(0), let v = fieldsQ.string(1) { f[n] = v } }
            fieldsQ.reset()
            var r = RefMeta(key: "", source: "zotero")
            creatorsQ.bind(1, id)
            while creatorsQ.step() {
                let p = RefMeta.Person(family: creatorsQ.string(0) ?? "", given: creatorsQ.string(1) ?? "")
                if p.family.isEmpty { continue }
                if creatorsQ.string(2) == "editor" { r.editors.append(p) } else { r.authors.append(p) }
            }
            creatorsQ.reset()
            switch items.string(1) ?? "" {
            case "journalArticle", "magazineArticle", "newspaperArticle", "conferencePaper", "preprint": r.type = "article"
            case "book": r.type = "book"
            case "bookSection": r.type = "chapter"
            case "report": r.type = "report"
            case "thesis": r.type = "thesis"
            case "webpage", "blogPost": r.type = "web"
            default: r.type = "other"
            }
            r.title = f["title"] ?? ""
            r.year = f["date"].flatMap { d in d.range(of: #"\d{4}"#, options: .regularExpression).map { String(d[$0]) } }
            r.container = f["publicationTitle"] ?? f["bookTitle"] ?? f["proceedingsTitle"] ?? f["websiteTitle"] ?? f["repository"]
            r.volume = f["volume"]; r.issue = f["issue"]; r.pages = f["pages"]
            r.publisher = f["publisher"] ?? f["institution"] ?? f["university"]
            r.edition = f["edition"]; r.doi = f["DOI"]; r.url = f["url"]
            let authorsLast = r.authors.map(\.family)
            r.key = bbt[id] ?? f["citationKey"] ?? Zotero.extraCitationKey(f["extra"])
                ?? Citation.makeKey(authors: authorsLast, year: r.year, title: r.title)
            out[r.key] = r
        }
        return out
    }

    /// A small BibTeX reader: @type{key, field = {value} | "value" | number, ...}. Nested braces are kept as text.
    static func fromBibTeX(_ text: String) -> [String: RefMeta] {
        var out: [String: RefMeta] = [:]
        let chars = Array(text)
        var i = 0
        func skipSpace() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
        while i < chars.count {
            guard chars[i] == "@" else { i += 1; continue }
            i += 1
            var type = ""
            while i < chars.count, chars[i].isLetter { type.append(chars[i]); i += 1 }
            skipSpace()
            guard i < chars.count, chars[i] == "{" || chars[i] == "(" else { continue }
            i += 1
            let lower = type.lowercased()
            if ["comment", "string", "preamble"].contains(lower) {
                var depth = 1
                while i < chars.count, depth > 0 { if chars[i] == "{" { depth += 1 } else if chars[i] == "}" { depth -= 1 }; i += 1 }
                continue
            }
            var key = ""
            while i < chars.count, chars[i] != "," { key.append(chars[i]); i += 1 }
            i += 1
            var fields: [String: String] = [:]
            var raw: [String: String] = [:]   // author and editor before cleaning: braces mark a group name
            while i < chars.count {
                skipSpace()
                if i < chars.count, chars[i] == "}" || chars[i] == ")" { i += 1; break }
                var name = ""
                while i < chars.count, chars[i] != "=", chars[i] != "}" { name.append(chars[i]); i += 1 }
                if i >= chars.count || chars[i] == "}" { i += 1; break }
                i += 1; skipSpace()
                var value = ""
                if i < chars.count, chars[i] == "{" {
                    var depth = 1; i += 1
                    while i < chars.count, depth > 0 {
                        if chars[i] == "{" { depth += 1 } else if chars[i] == "}" { depth -= 1; if depth == 0 { break } }
                        value.append(chars[i]); i += 1
                    }
                    i += 1
                } else if i < chars.count, chars[i] == "\"" {
                    i += 1
                    while i < chars.count, chars[i] != "\"" { value.append(chars[i]); i += 1 }
                    i += 1
                } else {
                    while i < chars.count, chars[i] != ",", chars[i] != "}" { value.append(chars[i]); i += 1 }
                }
                let field = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                fields[field] = cleanTeX(value)
                if field == "author" || field == "editor" { raw[field] = value }
                skipSpace()
                if i < chars.count, chars[i] == "," { i += 1 }
            }
            var r = RefMeta(key: key.trimmingCharacters(in: .whitespacesAndNewlines), source: "bibtex")
            switch lower {
            case "article": r.type = "article"
            case "book": r.type = "book"
            case "incollection", "inbook": r.type = "chapter"
            case "inproceedings", "conference": r.type = "article"
            case "techreport", "report": r.type = "report"
            case "phdthesis", "mastersthesis", "thesis": r.type = "thesis"
            case "online", "misc": r.type = fields["url"] != nil ? "web" : "other"
            default: r.type = "other"
            }
            r.authors = people(raw["author"])
            r.editors = people(raw["editor"])
            r.title = fields["title"] ?? ""
            r.year = (fields["year"] ?? fields["date"]).flatMap { d in d.range(of: #"\d{4}"#, options: .regularExpression).map { String(d[$0]) } }
            r.container = fields["journal"] ?? fields["journaltitle"] ?? fields["booktitle"]
            r.volume = fields["volume"]; r.issue = fields["number"] ?? fields["issue"]
            r.pages = fields["pages"]?.replacingOccurrences(of: "--", with: "\u{2013}")
            r.publisher = fields["publisher"] ?? fields["institution"] ?? fields["school"]
            r.edition = fields["edition"]; r.doi = fields["doi"]; r.url = fields["url"]
            if !r.key.isEmpty { out[r.key] = r }
        }
        return out
    }

    static func cleanTeX(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\\[a-zA-Z]+\{([^}]*)\}"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\&", with: "&").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Smith, John A. and Lee, K." or "John A. Smith and K. Lee". A name in braces, {World Health Organization},
    /// is one group name, and "and" inside braces does not separate names.
    static func people(_ s: String?) -> [RefMeta.Person] {
        guard let s, !s.isEmpty else { return [] }
        var names: [String] = [], cur = "", depth = 0
        let chars = Array(s)
        var k = 0
        while k < chars.count {
            let c = chars[k]
            if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
            if depth == 0, c.isWhitespace, k + 4 < chars.count, String(chars[k...(k + 4)]).lowercased() == " and ", chars[k + 4].isWhitespace {
                names.append(cur); cur = ""; k += 5; continue
            }
            cur.append(c); k += 1
        }
        names.append(cur)
        return names.compactMap { item in
            let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("{"), t.hasSuffix("}"), t.dropFirst().dropLast().allSatisfy({ $0 != "{" && $0 != "}" }) {
                let group = cleanTeX(String(t.dropFirst().dropLast()))
                return group.isEmpty ? nil : .init(family: group)
            }
            let n = cleanTeX(t)
            if n.isEmpty || n == "others" { return nil }
            if let c = n.firstIndex(of: ",") {
                return .init(family: String(n[..<c]).trimmingCharacters(in: .whitespaces),
                             given: String(n[n.index(after: c)...]).trimmingCharacters(in: .whitespaces))
            }
            let parts = n.split(separator: " ").map(String.init)
            return .init(family: parts.last ?? n, given: parts.dropLast().joined(separator: " "))
        }
    }

    /// All .bib files directly in a folder.
    static func bibFiles(in folder: URL?) -> [URL] {
        guard let folder else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "bib" }
    }

    /// Zotero first, then BibTeX files (which win for keys they define), then what the index knows.
    static func load(zotero: URL?, bibFiles: [URL], docs: [DocRow]) -> [String: RefMeta] {
        var out: [String: RefMeta] = [:]
        for d in docs where !d.isNote {
            out[d.citekey] = RefMeta(key: d.citekey, type: "other", authors: d.authors.map { .init(family: $0) },
                                     year: d.year, title: d.title, source: "index")
        }
        if let zotero { for (k, v) in fromZotero(dataDir: zotero) { out[k] = v } }
        for f in bibFiles { if let t = try? String(contentsOf: f, encoding: .utf8) { for (k, v) in fromBibTeX(t) { out[k] = v } } }
        return out
    }

    // MARK: APA 7 reference entries (chapter 9 and 10)

    static func initials(_ given: String) -> String {
        given.split(whereSeparator: { $0 == " " || $0 == "." }).map { part -> String in
            part.split(separator: "-").map { "\($0.prefix(1).uppercased())." }.joined(separator: "-")
        }.joined(separator: " ")
    }

    static func person(_ p: RefMeta.Person) -> String {
        let i = initials(p.given)
        return i.isEmpty ? p.family : "\(p.family), \(i)"
    }

    /// 1 to 20 authors listed, & before the last; 21 or more: first 19, ellipsis, last (9.8).
    static func authorList(_ a: [RefMeta.Person]) -> String {
        let names = a.map(person)
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]), & \(names[1])"
        case 3...20: return names.dropLast().joined(separator: ", ") + ", & " + names.last!
        default: return names.prefix(19).joined(separator: ", ") + ", . . . " + names.last!
        }
    }

    static func editorList(_ e: [RefMeta.Person]) -> String {
        let names = e.map { p -> String in let i = initials(p.given); return i.isEmpty ? p.family : "\(i) \(p.family)" }
        switch names.count {
        case 0: return ""
        case 1: return "\(names[0]) (Ed.)"
        case 2: return "\(names[0]) & \(names[1]) (Eds.)"
        default: return names.dropLast().joined(separator: ", ") + ", & " + names.last! + " (Eds.)"
        }
    }

    static func doiLink(_ r: RefMeta) -> String? {
        if let d = r.doi?.trimmingCharacters(in: .whitespaces), !d.isEmpty {
            let bare = d.replacingOccurrences(of: #"^(https?://(dx\.)?doi\.org/|doi:\s*)"#, with: "", options: [.regularExpression, .caseInsensitive])
            return "https://doi.org/\(bare)"
        }
        return r.url
    }

    /// "2" -> "2nd ed.", "3rd" -> "3rd ed."; text editions are kept.
    static func ordinalEdition(_ e: String) -> String {
        if e.lowercased().hasSuffix("ed.") { return e }
        guard let n = Int(e.prefix { $0.isNumber }) else { return e + " ed." }
        let suffix = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(suffix) ed."
    }

    static func ending(_ s: String) -> String { s.hasSuffix(".") || s.hasSuffix("?") || s.hasSuffix("!") ? s : s + "." }

    /// The entry as runs of (text, italic). `yearSuffix` is the a/b letter for same author, same year works.
    static func entry(_ r: RefMeta, yearSuffix: String = "") -> [(String, Bool)] {
        var runs: [(String, Bool)] = []
        let date = "(\(r.year ?? "n.d.")\(r.year == nil && !yearSuffix.isEmpty ? "-" : "")\(yearSuffix))."
        let who = authorList(r.authors)
        let pages = r.pages?.replacingOccurrences(of: "--", with: "\u{2013}").replacingOccurrences(of: "-", with: "\u{2013}")
        let titleItalic = ["book", "report", "thesis", "web", "other"].contains(r.type)
        // no author: the title moves to the author position (9.12)
        if who.isEmpty {
            runs.append((ending(r.title) + " ", titleItalic))
            runs.append((date + " ", false))
        } else {
            runs.append((ending(who) + " " + date + " ", false))
            if titleItalic {
                var t = r.title
                if let e = r.edition, !e.isEmpty, e != "1" { t += " (\(ordinalEdition(e)))" }
                runs.append((ending(t), true)); runs.append((" ", false))
            } else {
                runs.append((ending(r.title) + " ", false))
            }
        }
        switch r.type {
        case "article":
            if let c = r.container, !c.isEmpty {
                runs.append((c, true))
                if let v = r.volume, !v.isEmpty {
                    runs.append((", ", false)); runs.append((v, true))
                    if let i = r.issue, !i.isEmpty { runs.append(("(\(i))", false)) }
                }
                if let p = pages, !p.isEmpty { runs.append((", \(p)", false)) }
                runs.append((". ", false))
            }
        case "chapter":
            var s = "In "
            if !r.editors.isEmpty { s += editorList(r.editors) + ", " }
            runs.append((s, false))
            runs.append((r.container ?? "", true))
            if let p = pages, !p.isEmpty { runs.append((" (pp. \(p))", false)) }
            runs.append((". ", false))
            if let pub = r.publisher, !pub.isEmpty { runs.append((ending(pub) + " ", false)) }
        default:
            if let pub = r.publisher, !pub.isEmpty { runs.append((ending(pub) + " ", false)) }
            else if r.type == "web", let c = r.container, !c.isEmpty { runs.append((ending(c) + " ", false)) }
        }
        if let link = doiLink(r) { runs.append((link, false)) }
        // trim trailing space
        if var last = runs.popLast() { last.0 = last.0.trimmingCharacters(in: .whitespaces); runs.append(last) }
        return runs
    }

    /// What is missing for a complete APA entry; shown by the submission check.
    static func gaps(_ r: RefMeta) -> [String] {
        var g: [String] = []
        if r.source == "index" { return ["only the name and year from the PDF are known; add it to Zotero or a .bib file"] }
        if r.authors.contains(where: { $0.given.isEmpty }) { g.append("author initials") }
        if r.year == nil { g.append("year") }
        if r.type == "article" {
            if (r.container ?? "").isEmpty { g.append("journal") }
            if (r.volume ?? "").isEmpty { g.append("volume") }
            if (r.pages ?? "").isEmpty { g.append("pages") }
            if (r.doi ?? "").isEmpty && (r.url ?? "").isEmpty { g.append("DOI") }
        }
        if ["book", "report", "chapter"].contains(r.type) && (r.publisher ?? "").isEmpty { g.append("publisher") }
        return g
    }
}
