import Foundation
import PDFKit

/// Finds a passage on a page. The page text is compared with line-break hyphens joined
/// ("pres-\nsure" -> "pressure") and spacing collapsed, then the match is mapped back to the page's characters.
enum PassageLocator {
    /// Normalised UTF-16 text plus, for each unit, its index in the original string.
    static func normalize(_ s: String) -> (text: NSString, map: [Int]) {
        let u = Array(s.utf16)
        var out: [UInt16] = [], map: [Int] = []
        func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0xA0 }
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == 0x2D || c == 0xAD || c == 0x2010 {   // hyphen at a line end: join the word
                var j = i + 1
                while j < u.count && (u[j] == 0x20 || u[j] == 0x09) { j += 1 }
                if j < u.count && (u[j] == 0x0A || u[j] == 0x0D) {
                    while j < u.count && isSpace(u[j]) { j += 1 }
                    i = j; continue
                }
            }
            if isSpace(c) {
                if let last = out.last, last != 0x20 { out.append(0x20); map.append(i) }
                i += 1; continue
            }
            out.append(c); map.append(i); i += 1
        }
        return (String(utf16CodeUnits: out, count: out.count) as NSString, map)
    }

    static func selection(on page: PDFPage, for passage: String) -> PDFSelection? {
        guard let raw = page.string, !raw.isEmpty else { return nil }
        let (norm, map) = normalize(raw)
        let words = (normalize(passage).text as String).split(separator: " ").map(String.init)
        guard words.count >= 3, norm.length > 0 else { return nil }

        func find(_ ws: ArraySlice<String>, from: Int) -> NSRange? {
            guard from < norm.length else { return nil }
            let r = norm.range(of: ws.joined(separator: " "), options: [.caseInsensitive],
                               range: NSRange(location: from, length: norm.length - from))
            return r.location == NSNotFound ? nil : r
        }
        var start: NSRange?
        search: for n in [8, 5, 3] where words.count >= n {
            for offset in 0...min(2, words.count - n) {
                if let r = find(words[offset..<(offset + n)], from: 0) { start = r; break search }
            }
        }
        guard let s = start else { return nil }
        var endNorm = NSMaxRange(s)
        for n in [8, 5, 3] where words.count >= n {
            if let r = find(words.suffix(n), from: s.location) { endNorm = NSMaxRange(r); break }
        }
        let from = map[s.location]
        let to = map[max(s.location, endNorm - 1)] + 1
        return page.selection(for: NSRange(location: from, length: to - from))
    }
}
