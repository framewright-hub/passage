import Foundation
import Accelerate

enum Citation {
    static let stop: Set<String> = ["a", "an", "the", "on", "of", "in", "for", "to", "and", "with", "from", "at", "by", "is", "are"]

    /// authorYEARword, the Better BibTeX default shape, used when no key is stored.
    static func makeKey(authors: [String], year: String?, title: String) -> String {
        let name = (authors.first ?? "anon").folding(options: .diacriticInsensitive, locale: nil)
            .lowercased().filter { $0.isLetter }
        let word = title.lowercased().split(whereSeparator: { !$0.isLetter })
            .map(String.init).first { !stop.contains($0) } ?? ""
        return name + (year ?? "") + word
    }

    static func format(_ fmt: String, citekey: String, authors: [String], year: String?, page: String?, title: String = "") -> String {
        switch fmt {
        case "latex": return page.map { "\\cite[p.~\($0)]{\(citekey)}" } ?? "\\cite{\(citekey)}"
        case "apa", "plain": return apa(authors: authors, year: year, page: page, title: title)
        case "apa-narrative": return apa(authors: authors, year: year, page: page, title: title, narrative: true)
        default: return "[@\(citekey)" + (page.map { ", p. \($0)" } ?? "") + "]"
        }
    }

    /// Title words APA keeps lower case in title case (articles, short conjunctions and prepositions).
    private static let minor: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet",
                                             "as", "at", "by", "in", "of", "off", "on", "per", "to", "up", "via"]

    /// First few words of a title, in title case, for works without an author (APA 7, 8.14).
    static func shortTitle(_ title: String) -> String {
        let main = title.components(separatedBy: CharacterSet(charactersIn: ":?.")).first ?? title
        let words = main.split(separator: " ").prefix(4).map(String.init)
        return words.enumerated().map { i, w in
            let lw = w.lowercased()
            if i > 0 && minor.contains(lw) { return lw }
            // keep acronyms and words with inner capitals as they are
            if w.dropFirst().contains(where: { $0.isUppercase }) { return w }
            return lw.prefix(1).uppercased() + lw.dropFirst()
        }.joined(separator: " ")
    }

    /// APA 7 in-text citation (8.17, 8.13, 8.25): (Smith, 2021, p. 4), (Smith & Lee, 2021, p. 4),
    /// (Smith et al., 2021, p. 4); narrative: Smith and Lee (2021, p. 4); no date: n.d.; no author: ("Short Title," 2021).
    static func apa(authors: [String], year: String?, page: String?, title: String, narrative: Bool = false) -> String {
        let date = year ?? "n.d."
        let pageText = page.map { p -> String in
            let range = p.contains("-") || p.contains("\u{2013}") || p.contains(",")
            return (range ? ", pp. " : ", p. ") + p.replacingOccurrences(of: "--", with: "\u{2013}").replacingOccurrences(of: "-", with: "\u{2013}")
        } ?? ""
        if authors.isEmpty {
            let t = shortTitle(title)
            return narrative ? "\u{201C}\(t)\u{201D} (\(date)\(pageText))" : "(\u{201C}\(t),\u{201D} \(date)\(pageText))"
        }
        let who: String
        switch authors.count {
        case 1: who = authors[0]
        case 2: who = narrative ? "\(authors[0]) and \(authors[1])" : "\(authors[0]) & \(authors[1])"
        default: who = "\(authors[0]) et al."
        }
        return narrative ? "\(who) (\(date)\(pageText))" : "(\(who), \(date)\(pageText))"
    }

    /// A quotation with its citation. APA 7 (8.27): quotes of 40 words or more are block quotes without
    /// quotation marks, with the citation after the final punctuation.
    static func quote(_ text: String, citation: String, format: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if format == "apa" || format == "plain" {
            if Extract.wordCount(t) >= 40 { return "\(t) \(citation)" }
            // short quote: the citation goes inside the sentence, before the final period
            var body = t
            var end = ""
            if let last = body.last, ".!?".contains(last) { end = last == "." ? "." : String(last); body.removeLast() }
            return end == "." ? "\u{201C}\(body)\u{201D} \(citation)." : "\u{201C}\(body)\(end)\u{201D} \(citation)."
        }
        return "\u{201C}\(t)\u{201D} \(citation)"
    }
}

struct Hit {
    var chunkID: Int64
    var score: Double
    var kind: String
    var text: String
    var comment: String?
    var pageLabel: String?
    var pageIndex: Int?
    var title: String
    var authors: [String]
    var year: String?
    var citekey: String
    var path: String
}

final class Searcher {
    let store: Store
    let embedder: Embedder
    private var matrix: [Float] = []        // rows of normalised sentence vectors
    private var rowChunk: [Int64] = []
    private var loaded = false

    init(store: Store, embedder: Embedder) { self.store = store; self.embedder = embedder }

    private func load() throws {
        if loaded { return }
        let s = try store.db.prepare("SELECT chunk_id, vec FROM vecs")
        while s.step() {
            let d = s.data(1)
            guard d.count == embedder.dim * 4 else { continue }
            rowChunk.append(s.int(0))
            d.withUnsafeBytes { matrix.append(contentsOf: $0.bindMemory(to: Float.self)) }
        }
        loaded = true
    }

    /// Cosine score of a text against every passage: a passage scores as its best-matching sentence.
    func allScores(_ query: String) throws -> [Int64: Float] {
        try load()
        guard !rowChunk.isEmpty, let q = embedder.vector(query, isQuery: true) else { return [:] }
        var scores = [Float](repeating: 0, count: rowChunk.count)
        cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(rowChunk.count), Int32(embedder.dim),
                    1, matrix, Int32(embedder.dim), q, 1, 0, &scores, 1)
        var best: [Int64: Float] = [:]
        for (i, c) in rowChunk.enumerated() where scores[i] > (best[c] ?? -2) { best[c] = scores[i] }
        return best
    }

    /// Meaning search: each passage scores as its best-matching sentence.
    func vector(_ query: String, limit: Int) throws -> [(Int64, Double)] {
        let best = try allScores(query)
        // equal scores: the passage indexed first comes first, so results do not change between runs
        return best.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map { ($0.key, Double($0.value)) }
    }

    /// The passages with these ids as hits (in the order given), with their scores.
    func hits(for ranked: [(Int64, Double)]) throws -> [Hit] {
        let s = try store.db.prepare("SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id WHERE c.id = ?")
        var hits: [Hit] = []
        for (id, score) in ranked {
            s.bind(1, id)
            if s.step() { var h = Store.hit(from: s); h.score = score; hits.append(h) }
            s.reset()
        }
        return hits
    }

    /// Vector of any text (not a query), for comparing two passages.
    func vector(of text: String) -> [Float]? { embedder.vector(text, isQuery: false) }

    /// Keyword search with BM25 ranking over stemmed words (any word may match).
    func keyword(_ query: String, limit: Int) throws -> [(Int64, Double)] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count > 1 && !Citation.stop.contains($0) }
        guard !words.isEmpty else { return [] }
        let match = words.map { "\"\($0)\"" }.joined(separator: " OR ")
        let s = try store.db.prepare("SELECT rowid, bm25(chunks_fts) FROM chunks_fts WHERE chunks_fts MATCH ? ORDER BY bm25(chunks_fts) LIMIT ?")
        s.bind(1, match); s.bind(2, Int64(limit))
        var out: [(Int64, Double)] = []
        while s.step() { out.append((s.int(0), -s.double(1))) }
        return out
    }

    /// Mimics Zotero's full-text search: every word must occur (in one passage here, which is
    /// stricter than Zotero's whole-document match but kinder in ranking), results in library order.
    func allWords(_ query: String, limit: Int) throws -> [(Int64, Double)] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count > 1 && !Citation.stop.contains($0) }
        guard !words.isEmpty else { return [] }
        let s = try store.db.prepare("SELECT rowid FROM chunks_fts WHERE chunks_fts MATCH ? ORDER BY rowid LIMIT ?")
        s.bind(1, words.map { "\"\($0)\"" }.joined(separator: " AND ")); s.bind(2, Int64(limit))
        var out: [(Int64, Double)] = []
        while s.step() { out.append((s.int(0), 1)) }
        return out
    }

    /// Reciprocal rank fusion of both lists.
    func hybrid(_ query: String, limit: Int) throws -> [(Int64, Double)] {
        let k = 60.0
        var fused: [Int64: Double] = [:]
        for (rank, (id, _)) in try vector(query, limit: 100).enumerated() { fused[id, default: 0] += 1 / (k + Double(rank + 1)) }
        for (rank, (id, _)) in try keyword(query, limit: 100).enumerated() { fused[id, default: 0] += 1 / (k + Double(rank + 1)) }
        // equal fused scores are common (first in one list and second in the other, and the other way round):
        // the passage indexed first comes first, so results do not change between runs
        return fused.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map { ($0.key, $0.value) }
    }

    func search(_ query: String, mode: String, limit: Int) throws -> [Hit] {
        let ranked: [(Int64, Double)]
        switch mode {
        case "keyword": ranked = try keyword(query, limit: limit)
        case "allwords": ranked = try allWords(query, limit: limit)
        case "vector": ranked = try vector(query, limit: limit)
        default: ranked = try hybrid(query, limit: limit)
        }
        let s = try store.db.prepare("""
            SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id WHERE c.id = ?
            """)
        var hits: [Hit] = []
        for (id, score) in ranked {
            s.bind(1, id)
            if s.step() { var h = Store.hit(from: s); h.score = score; hits.append(h) }
            s.reset()
        }
        return hits
    }
}
