import Foundation
import CoreGraphics

/// Tables read from the picture of a PDF page (0.10.0). Vision gives the text with boxes; this turns boxes into rows and
/// columns and the rows into Markdown and into sentences the search can match. No model is involved: it is geometry,
/// so a table that is read wrongly is visible in the Markdown, and the text of the page is never replaced.
enum Tables {
    /// One piece of recognised text on a page. Coordinates are fractions of the page, y from the bottom (as Vision gives them).
    struct Box: Equatable { var text: String; var x: Double; var y: Double; var w: Double; var h: Double
        var midY: Double { y + h / 2 }
        var maxX: Double { x + w }
    }

    struct Table: Equatable {
        var caption: String?
        var rows: [[String]]          // rows[0] is the header
        var columns: Int { rows.first?.count ?? 0 }
    }

    /// A page is worth rendering when its text layer has lines that look like table rows (several numbers on a line),
    /// or says "Table 3". Keeps the reading to the pages that need it.
    static func looksTabular(lines: [String]) -> Bool {
        var numeric = 0
        for l in lines {
            let tokens = l.split(whereSeparator: { $0.isWhitespace })
            let nums = tokens.filter { $0.contains(where: \.isNumber) && $0.count <= 12 }.count
            if nums >= 3 { numeric += 1 }
        }
        if numeric >= 4 { return true }
        return lines.contains { $0.range(of: #"^\s*Table\s+[0-9IVX]+[.:]"#, options: .regularExpression) != nil } && numeric >= 2
    }

    /// Tables found among the boxes of one page.
    static func find(in boxes: [Box]) -> [Table] {
        let clean = boxes.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.w > 0 && $0.h > 0 }
        guard clean.count >= 6 else { return [] }
        // rows: boxes whose middles sit within a fraction of the typical height
        let heights = clean.map { $0.h }.sorted()
        let tol = max(heights[heights.count / 2] * 0.6, 0.002)
        var rows: [[Box]] = []
        for b in clean.sorted(by: { $0.midY > $1.midY }) {
            if let last = rows.last, abs(last[0].midY - b.midY) <= tol { rows[rows.count - 1].append(b) } else { rows.append([b]) }
        }
        rows = rows.map { merge($0.sorted { $0.x < $1.x }) }
        // runs of rows with at least two cells
        var tables: [Table] = []
        var i = 0
        while i < rows.count {
            guard rows[i].count >= 2 else { i += 1; continue }
            var j = i
            while j < rows.count, rows[j].count >= 2, (j == i || rows[j - 1][0].midY - rows[j][0].midY < tol * 6) { j += 1 }
            if j - i >= 3, let t = build(Array(rows[i..<j]), caption: caption(before: i, rows: rows)) { tables.append(t) }
            i = max(j, i + 1)
        }
        return tables
    }

    /// Words that sit closer than one line height belong to the same cell; a wider gap starts the next cell.
    static func merge(_ row: [Box]) -> [Box] {
        var out: [Box] = []
        for b in row {
            if var last = out.last, b.x - last.maxX < max(last.h, b.h) * 0.55 {
                last.text += " " + b.text
                last.w = max(last.maxX, b.maxX) - last.x
                last.h = max(last.h, b.h)
                out[out.count - 1] = last
            } else { out.append(b) }
        }
        return out
    }

    private static func caption(before i: Int, rows: [[Box]]) -> String? {
        guard i > 0 else { return nil }
        let line = rows[i - 1].map { $0.text }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.range(of: #"^Table\s+[0-9IVX]+"#, options: .regularExpression) != nil ? line : nil
    }

    private static func build(_ rows: [[Box]], caption: String?) -> Table? {
        // column bands: x ranges that cells overlap in, merged across rows
        var spans = rows.flatMap { $0 }.map { ($0.x, $0.maxX) }.sorted { $0.0 < $1.0 }
        var bands: [(Double, Double)] = []
        for s in spans {
            if let last = bands.last, s.0 <= last.1 { bands[bands.count - 1].1 = max(last.1, s.1) } else { bands.append(s) }
        }
        spans.removeAll()
        guard bands.count >= 2, bands.count <= 12 else { return nil }
        var grid: [[String]] = []
        for r in rows {
            var cells = [String](repeating: "", count: bands.count)
            for b in r {
                let c = bands.firstIndex { b.x + b.w / 2 >= $0.0 && b.x + b.w / 2 <= $0.1 } ?? 0
                cells[c] = cells[c].isEmpty ? b.text : cells[c] + " " + b.text
            }
            grid.append(cells.map { $0.trimmingCharacters(in: .whitespaces) })
        }
        // a column of running text beside the table (two-column layout) is not part of it
        let keep = bands.indices.filter { c in
            let w = grid.map { $0[c] }.filter { !$0.isEmpty }.map { $0.split(whereSeparator: { $0.isWhitespace }).count }.sorted()
            return w.isEmpty ? false : w[w.count / 2] <= 5
        }
        guard keep.count >= 2 else { return nil }
        if keep.count < bands.count { grid = grid.map { r in keep.map { r[$0] } }; bands = keep.map { bands[$0] } }
        // a real table fills most of its cells
        let filled = grid.flatMap { $0 }.filter { !$0.isEmpty }.count
        guard Double(filled) / Double(grid.count * bands.count) >= 0.6 else { return nil }
        // prose set in columns, author blocks and figure legends are not tables: table cells are short and mostly numeric
        let cells = grid.flatMap { $0 }.filter { !$0.isEmpty }
        let words = cells.map { $0.split(whereSeparator: { $0.isWhitespace }).count }.sorted()
        let median = words[words.count / 2]
        let numeric = Double(cells.filter { $0.contains(where: \.isNumber) }.count) / Double(cells.count)
        let longest = words.last ?? 0
        guard median <= 4, longest <= 14, numeric >= (bands.count == 2 ? 0.5 : 0.3) else { return nil }
        // the header row has no numbers in a table with numbers
        return Table(caption: caption, rows: grid)
    }

    static func markdown(_ t: Table) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|") }
        var out: [String] = []
        if let c = t.caption { out.append(c); out.append("") }
        guard let head = t.rows.first else { return out.joined(separator: "\n") }
        out.append("| " + head.map(esc).joined(separator: " | ") + " |")
        out.append("|" + head.map { _ in " --- " }.joined(separator: "|") + "|")
        for r in t.rows.dropFirst() { out.append("| " + r.map(esc).joined(separator: " | ") + " |") }
        return out.joined(separator: "\n")
    }

    /// One sentence per row, so the search can match a row by its meaning: "Model A: BLEU 31.2; Params 60M".
    static func sentences(_ t: Table, maxRows: Int = 40) -> [String] {
        guard let head = t.rows.first else { return [] }
        var out: [String] = []
        if let c = t.caption { out.append(c) }
        for r in t.rows.dropFirst().prefix(maxRows) {
            let label = r.first ?? ""
            let rest = zip(head.dropFirst(), r.dropFirst()).filter { !$0.1.isEmpty }.map { "\($0.0) \($0.1)" }
            out.append(label + ": " + rest.joined(separator: "; ") + ".")
        }
        return out
    }
}
