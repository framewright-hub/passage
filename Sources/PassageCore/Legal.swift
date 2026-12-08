import Foundation

/// Court opinions among the papers (forensic psychology cites Daubert and the like): recognised from the title, cited
/// as a case with the page of the reporter rather than the page of the PDF.
enum Legal {
    struct Case: Equatable {
        var name: String            // Daubert v. Merrell Dow Pharmaceuticals, Inc.
        var volume: String?         // 509
        var reporter: String?       // U.S.
        var firstPage: String?      // 579
        var court: String?          // only when the reporter does not say it (lower courts)
        var year: String?           // 1993
    }

    private static let reporterPattern = #"(\d{1,3})\s+(U\.\s?S\.|S\.\s?Ct\.|L\.\s?Ed\.(?:\s?2d)?|F\.\s?Supp\.(?:\s?[23]d)?|F\.\s?(?:2d|3d|4th)|F\.|A\.\s?(?:2d|3d)|P\.\s?(?:2d|3d)|N\.E\.(?:\s?[23]d)?|N\.W\.(?:\s?2d)?|S\.W\.(?:\s?[23]d)?|S\.E\.(?:\s?2d)?|So\.\s?(?:2d|3d)?)\s+(\d{1,4})"#

    /// "Daubert v. Merrell Dow Pharmaceuticals, Inc., 509 U.S. 579 (1993)" and similar titles. Works whose title has no
    /// " v. " are not treated as cases: statutes and standards are cited like any other document.
    static func detect(title: String) -> Case? {
        guard title.range(of: #"\sv\.?\s"#, options: .regularExpression) != nil else { return nil }
        var t = title
        for sep in [" | ", " \u{2014} ", " - ", " \u{2013} "] { if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) } }
        var c = Case(name: t.trimmingCharacters(in: .whitespaces))
        if let m = try? NSRegularExpression(pattern: reporterPattern).firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) {
            let ns = t as NSString
            c.volume = ns.substring(with: m.range(at: 1))
            c.reporter = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: #"\.\s"#, with: ".", options: .regularExpression)
            c.firstPage = ns.substring(with: m.range(at: 3))
            // the name stops where the citation starts
            c.name = ns.substring(to: m.range.location).trimmingCharacters(in: CharacterSet(charactersIn: ", ")).trimmingCharacters(in: .whitespaces)
        }
        if let m = try? NSRegularExpression(pattern: #"\(([^()]*?)\s*(\d{4})\)"#).firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) {
            let ns = title as NSString
            c.year = ns.substring(with: m.range(at: 2))
            let court = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !court.isEmpty, c.reporter != "U.S." { c.court = court }
            c.name = c.name.replacingOccurrences(of: #"\s*\([^()]*\d{4}\)\s*$"#, with: "", options: .regularExpression)
        }
        // "Name (1993)" when no reporter was found: take the year from the end of the title
        if c.year == nil, let r = title.range(of: #"\b(19|20)\d{2}\b"#, options: [.regularExpression, .backwards]) { c.year = String(title[r]) }
        return c.name.contains(" v") ? c : nil
    }

    /// The case as a citation. Parenthetical: (Name, 1993, p. 590); narrative: Name (1993, p. 590). With a reporter and
    /// `reporterPage` the full form is used for the quotation: Name, 509 U.S. 579, 590 (1993).
    static func citation(_ c: Case, page: String?, narrative: Bool) -> String {
        let year = c.year ?? "n.d."
        let pin = page.map { ", p. \($0)" } ?? ""
        return narrative ? "\(c.name) (\(year)\(pin))" : "(\(c.name), \(year)\(pin))"
    }

    /// Name, 509 U.S. 579, 590 (1993): the form for a reference list entry or a full citation in the text.
    static func full(_ c: Case, page: String?) -> String {
        var s = c.name
        if let v = c.volume, let r = c.reporter, let f = c.firstPage {
            s += ", \(v) \(r) \(f)" + (page.map { ", \($0)" } ?? "")
        }
        let paren = [c.court, c.year].compactMap { $0 }.joined(separator: " ")
        return paren.isEmpty ? s : s + " (\(paren))"
    }

    /// Reporter page of every passage of an opinion, from star pages ("*590" or "[*590]") printed in the text.
    /// A passage is on the page that was open where it starts; before the first marker the opinion's first page applies.
    static func reporterPages(passages: [(id: Int64, text: String)], firstPage: String?) -> [Int64: String] {
        let rx = try! NSRegularExpression(pattern: #"\[?\*(\d{1,4})\]?"#)
        var current = firstPage
        var out: [Int64: String] = [:]
        for p in passages {
            let ns = p.text as NSString
            let marks = rx.matches(in: p.text, range: NSRange(location: 0, length: ns.length))
            // a marker at the very start of the passage means the passage is on that page
            if let first = marks.first, first.range.location <= 2 { current = ns.substring(with: first.range(at: 1)) }
            if let c = current { out[p.id] = c }
            if let last = marks.last { current = ns.substring(with: last.range(at: 1)) }
        }
        return out
    }
}
