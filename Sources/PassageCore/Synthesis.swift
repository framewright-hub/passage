import Foundation

/// A synthesis matrix: one row per work, one column per theme (a topic tag or a thesis chapter),
/// each cell the highlights of that work on that theme. Built only from what the student has marked and filed.
struct Synthesis {
    struct Row: Equatable {
        var citekey: String; var title: String; var cells: [Int]
        /// the highlights (chunk ids) behind each cell, so a cell can be opened
        var hits: [[Int64]] = []
        var total: Int { cells.reduce(0, +) }
    }
    enum Mode: String, CaseIterable { case both = "Both", chapters = "Chapters", tags = "Tags" }
    static func isChapter(_ column: String) -> Bool { !column.hasPrefix("#") }
    var columns: [String]
    var rows: [Row]

    /// - tags: highlight key -> topic tags from the on-device reading
    /// - chapterOf: the chapter name a highlight is filed under, if any
    static func build(hits: [Hit], tags: (Hit) -> [String], chapterOf: (Hit) -> String?, maxColumns: Int = 20, mode: Mode = .both) -> Synthesis {
        var perHit: [(hit: Hit, themes: [String])] = []
        var count: [String: Int] = [:]
        for h in hits {
            var themes = mode == .chapters ? [] : tags(h).map { "#" + $0 }
            if mode != .tags, let c = chapterOf(h) { themes.append(c) }
            guard !themes.isEmpty else { continue }
            perHit.append((h, themes))
            for t in Set(themes) { count[t, default: 0] += 1 }
        }
        // chapters first, in the order of the thesis; then tags, the most used first
        let chapterCols = count.keys.filter { isChapter($0) }.sorted()
        let tagCols = count.filter { !isChapter($0.key) }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { $0.key }
        let columns = Array((chapterCols + tagCols).prefix(maxColumns))
        let at = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1, $0) })
        var rowsByKey: [String: Row] = [:], order: [String] = []
        for (h, themes) in perHit {
            let key = h.citekey
            if rowsByKey[key] == nil { rowsByKey[key] = Row(citekey: key, title: h.title, cells: [Int](repeating: 0, count: columns.count), hits: [[Int64]](repeating: [], count: columns.count)); order.append(key) }
            for t in Set(themes) { if let i = at[t] { rowsByKey[key]!.cells[i] += 1; rowsByKey[key]!.hits[i].append(h.chunkID) } }
        }
        let rows = order.compactMap { rowsByKey[$0] }.filter { $0.cells.contains { $0 > 0 } }
            .sorted { $0.title.lowercased() < $1.title.lowercased() }
        return Synthesis(columns: columns, rows: rows)
    }

    /// Every highlight in one column, in the order of the rows.
    func hits(inColumn i: Int) -> [(citekey: String, id: Int64)] { rows.flatMap { r in r.hits[i].map { (r.citekey, $0) } } }
    func total(column i: Int) -> Int { rows.reduce(0) { $0 + $1.cells[i] } }

    /// Cells with a count, plus a row of totals. Quoted as RFC 4180; a leading = + - @ is neutralised for spreadsheets.
    func csv(citation: (String) -> String) -> String {
        func q(_ s: String) -> String {
            var t = s
            if let f = t.first, "=+-@".contains(f) { t = "'" + t }
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines = [([ "Work" ] + columns).map(q).joined(separator: ",")]
        for r in rows { lines.append(([citation(r.citekey)] + r.cells.map { $0 == 0 ? "" : String($0) }).map(q).joined(separator: ",")) }
        let totals = columns.indices.map { i in rows.reduce(0) { $0 + $1.cells[i] } }
        lines.append((["Total"] + totals.map(String.init)).map(q).joined(separator: ","))
        return lines.joined(separator: "\n") + "\n"
    }
}
