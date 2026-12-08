import Foundation

/// Missing reference details (initials, journal, volume, issue, pages, DOI) looked up at Crossref, the registry
/// behind DOIs. Only when the student presses Find Online and agrees; the request carries the DOI, or the title,
/// first author and year, and nothing else. No account, key or e-mail address is sent.
///
/// What is found never changes Zotero or a .bib file. It is kept in completed-references.json next to the index
/// and only fills fields that are empty: whatever Zotero or BibTeX says always wins.
enum Crossref {
    static let api = "https://api.crossref.org/works"

    enum LookupError: LocalizedError {
        case notFound, network(String), badAnswer
        var errorDescription: String? {
            switch self {
            case .notFound: return "Crossref has no record that matches this paper closely enough. Check the title, or add the DOI in Zotero or your .bib file."
            case .network(let m): return "Crossref could not be reached: \(m)"
            case .badAnswer: return "Crossref sent an answer Passage could not read."
            }
        }
    }

    // MARK: looking up

    /// The record for a paper: by DOI when one is known, otherwise the closest match for title, author and year.
    static func lookup(_ r: RefMeta) async throws -> RefMeta {
        if let doi = bareDOI(r.doi) {
            let enc = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? doi
            guard let url = URL(string: api + "/" + enc) else { throw LookupError.notFound }
            let json = try await get(url)
            guard let msg = json["message"] as? [String: Any], let found = record(msg, key: r.key) else { throw LookupError.badAnswer }
            return found
        }
        guard var c = URLComponents(string: api) else { throw LookupError.badAnswer }
        let query = [r.title, r.authors.first?.family ?? "", r.year ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        c.queryItems = [URLQueryItem(name: "query.bibliographic", value: query), URLQueryItem(name: "rows", value: "5")]
        guard let url = c.url else { throw LookupError.badAnswer }
        let json = try await get(url)
        guard let items = (json["message"] as? [String: Any])?["items"] as? [[String: Any]] else { throw LookupError.badAnswer }
        let candidates = items.compactMap { record($0, key: r.key) }
        guard let best = bestMatch(for: r, among: candidates) else { throw LookupError.notFound }
        return best
    }

    /// Crossref answers 429 when its public pool is busy. Wait as long as Retry-After says (if it says), otherwise
    /// 2 s, then 8 s, never more than 30 s, and give up after the third try (audit 0.6.0, C4).
    private static func get(_ url: URL) async throws -> [String: Any] {
        var attempt = 0
        while true {
            do { return try await getOnce(url) }
            catch Busy.wait(let after) {
                attempt += 1
                guard attempt < 3 else { throw LookupError.network("Crossref is busy right now. Try again in a minute.") }
                let seconds = min(after ?? (attempt == 1 ? 2 : 8), 30)
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    enum Busy: Error { case wait(Double?) }

    static func retryAfter(_ value: String?) -> Double? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), let s = Double(v), s >= 0 else { return nil }
        return s
    }

    private static func getOnce(_ url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Passage/\(appVersion) (https://github.com/framewright-hub/passage)", forHTTPHeaderField: "User-Agent")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw LookupError.network(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw LookupError.notFound }
        if code == 429 || code == 503 { throw Busy.wait(retryAfter((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After"))) }
        guard code == 200 else { throw LookupError.network("HTTP \(code)") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LookupError.badAnswer }
        return json
    }

    // MARK: reading a record

    /// A Crossref work as a reference. nil without a title.
    static func record(_ m: [String: Any], key: String) -> RefMeta? {
        func first(_ k: String) -> String? { (m[k] as? [String])?.first.map(clean).flatMap { $0.isEmpty ? nil : $0 } }
        func text(_ k: String) -> String? { (m[k] as? String).map(clean).flatMap { $0.isEmpty ? nil : $0 } }
        guard var title = first("title") else { return nil }
        if let sub = first("subtitle"), !title.lowercased().contains(sub.lowercased()) { title += ": " + sub }
        func people(_ k: String) -> [RefMeta.Person] {
            ((m[k] as? [[String: Any]]) ?? []).compactMap { p in
                if let f = p["family"] as? String { return .init(family: clean(f), given: clean(p["given"] as? String ?? "")) }
                if let n = p["name"] as? String { return .init(family: clean(n)) }   // a group author
                return nil
            }
        }
        var r = RefMeta(key: key)
        r.type = kind(m["type"] as? String ?? "")
        r.authors = people("author")
        r.editors = people("editor")
        r.year = year(m)
        r.title = title
        r.container = first("container-title")
        r.volume = text("volume")
        r.issue = text("issue")
        r.pages = text("page")
        r.publisher = text("publisher")
        r.edition = text("edition-number")
        r.doi = text("DOI")
        r.source = "crossref"
        return r
    }

    static func kind(_ t: String) -> String {
        switch t {
        case "journal-article": return "article"
        case "book", "monograph", "edited-book", "reference-book": return "book"
        case "book-chapter", "proceedings-article", "reference-entry": return "chapter"
        case "report", "report-component": return "report"
        case "dissertation": return "thesis"
        default: return "other"
        }
    }

    static func year(_ m: [String: Any]) -> String? {
        for k in ["issued", "published-print", "published-online", "published", "created"] {
            if let parts = (m[k] as? [String: Any])?["date-parts"] as? [[Any]], let y = parts.first?.first {
                if let n = y as? Int { return String(n) }
                if let n = y as? NSNumber { return n.stringValue }
            }
        }
        return nil
    }

    /// Titles come with JATS or HTML markup (<i>, <sub>) and entities.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func bareDOI(_ d: String?) -> String? {
        guard let d = d?.trimmingCharacters(in: .whitespaces), !d.isEmpty else { return nil }
        let b = d.replacingOccurrences(of: #"^(https?://(dx\.)?doi\.org/|doi:\s*)"#, with: "", options: [.regularExpression, .caseInsensitive])
        return b.hasPrefix("10.") ? b : nil
    }

    // MARK: matching

    static let stopWords: Set<String> = ["and", "the", "of", "an", "in", "on", "for", "to", "with", "from", "by", "at", "or", "is", "are"]

    /// Share of title words in common (0...1), ignoring case, accents, punctuation and small words. A title is also
    /// compared without its subtitle, since Zotero often has only the main title and Crossref both.
    static func similarity(_ a: String, _ b: String) -> Double {
        func words(_ s: String) -> Set<String> {
            Set(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 && !stopWords.contains($0) })
        }
        func jaccard(_ x: Set<String>, _ y: Set<String>) -> Double {
            x.isEmpty || y.isEmpty ? 0 : Double(x.intersection(y).count) / Double(x.union(y).count)
        }
        func main(_ s: String) -> String { s.components(separatedBy: ":").first ?? s }
        return max(jaccard(words(a), words(b)), jaccard(words(main(a)), words(main(b))))
    }

    /// The candidate whose title is closest, if it is close enough and does not contradict the year or first author.
    static func bestMatch(for r: RefMeta, among candidates: [RefMeta]) -> RefMeta? {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let scored = candidates.compactMap { c -> (RefMeta, Double)? in
            if let y = r.year, let cy = c.year, y != cy { return nil }
            if let a = r.authors.first?.family, !a.isEmpty, let ca = c.authors.first?.family, fold(a) != fold(ca) { return nil }
            return (c, similarity(r.title, c.title))
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 0.75 else { return nil }
        return best.0
    }

    // MARK: filling gaps

    /// `base` with its empty fields filled from `found`. A reference only known from the index (name and year read
    /// from the PDF) takes the whole record; one from Zotero or BibTeX keeps every value it has.
    static func fill(_ base: RefMeta, from found: RefMeta) -> RefMeta {
        if base.source == "index" { var r = found; r.key = base.key; return r }
        var r = base
        func empty(_ s: String?) -> Bool { (s ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        if r.authors.isEmpty { r.authors = found.authors }
        else {
            // initials for authors listed by family name only, matched by family name
            let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            for i in r.authors.indices where r.authors[i].given.isEmpty {
                if let f = found.authors.first(where: { fold($0.family) == fold(r.authors[i].family) }) { r.authors[i].given = f.given }
            }
        }
        if r.editors.isEmpty { r.editors = found.editors }
        if empty(r.year) { r.year = found.year }
        if empty(r.title) { r.title = found.title }
        if empty(r.container) { r.container = found.container }
        if empty(r.volume) { r.volume = found.volume }
        if empty(r.issue) { r.issue = found.issue }
        if empty(r.pages) { r.pages = found.pages }
        if empty(r.publisher) && r.type != "article" { r.publisher = found.publisher }   // APA 7 names no publisher for articles
        if empty(r.edition) { r.edition = found.edition }
        if empty(r.doi) { r.doi = found.doi }   // APA 7 prefers the DOI to a URL when there is one
        return r
    }

    /// What filling would change, as (field, now, after) for the preview the student confirms.
    static func changes(_ before: RefMeta, _ after: RefMeta) -> [(String, String, String)] {
        func names(_ p: [RefMeta.Person]) -> String { References.authorList(p) }
        let rows: [(String, String?, String?)] = [
            ("Type", before.source == "index" ? nil : before.type, after.type),
            ("Authors", names(before.authors), names(after.authors)),
            ("Editors", names(before.editors), names(after.editors)),
            ("Year", before.year, after.year), ("Title", before.title, after.title),
            ("Journal or book", before.container, after.container), ("Volume", before.volume, after.volume),
            ("Issue", before.issue, after.issue), ("Pages", before.pages, after.pages),
            ("Publisher", before.publisher, after.publisher), ("Edition", before.edition, after.edition),
            ("DOI", before.doi, after.doi),
        ]
        return rows.compactMap { f, a, b in
            let x = a ?? "", y = b ?? ""
            return x == y || y.isEmpty ? nil : (f, x.isEmpty ? "missing" : x, y)
        }
    }

    // MARK: the student's confirmed completions

    static func fileURL(supportDir: URL) -> URL { supportDir.appendingPathComponent("completed-references.json") }

    static func load(supportDir: URL) -> [String: RefMeta] {
        guard let d = try? Data(contentsOf: fileURL(supportDir: supportDir)) else { return [:] }
        return (try? JSONDecoder().decode([String: RefMeta].self, from: d)) ?? [:]
    }

    static func save(_ c: [String: RefMeta], supportDir: URL) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(c).write(to: fileURL(supportDir: supportDir), options: .atomic)
    }

    /// References with the confirmed completions applied (gaps only).
    static func apply(_ refs: [String: RefMeta], supportDir: URL) -> [String: RefMeta] {
        let c = load(supportDir: supportDir)
        guard !c.isEmpty else { return refs }
        var out = refs
        for (k, found) in c { if let base = out[k] { out[k] = fill(base, from: found) } }
        return out
    }
}
