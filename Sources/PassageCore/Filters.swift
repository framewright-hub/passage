import Foundation

/// Narrowing of search results (0.7.0): by year of publication and by where a passage comes from.
struct HitFilter: Equatable {
    var fromYear: Int?
    var toYear: Int?
    /// "all", "papers", "highlights", "notes"
    var kind = "all"

    var isActive: Bool { fromYear != nil || toYear != nil || kind != "all" }

    func year(of hit: Hit) -> Int? {
        guard let y = hit.year else { return nil }
        let digits = y.prefix(4)
        return digits.count == 4 ? Int(digits) : nil
    }

    func matches(_ hit: Hit) -> Bool {
        switch kind {
        case "papers": if !((hit.kind == "text" || hit.kind == "table") && !hit.citekey.hasPrefix("note:")) { return false }
        case "highlights": if !(hit.kind == "highlight" || hit.kind == "comment") { return false }
        case "notes": if !hit.citekey.hasPrefix("note:") { return false }
        default: break
        }
        // notes have no year of their own, and a year range is about published work: a note passes it
        if hit.citekey.hasPrefix("note:") { return true }
        if fromYear != nil || toYear != nil {
            // a work with no date cannot be placed in a range, so it is left out when a range is set
            guard let y = year(of: hit) else { return false }
            if let f = fromYear, y < f { return false }
            if let t = toYear, y > t { return false }
        }
        return true
    }

    func apply(_ hits: [Hit]) -> [Hit] { isActive ? hits.filter(matches) : hits }
}

/// Folders left out of the index (interview transcripts, case files, anything under an ethics approval).
enum Exclusions {
    /// True when `path` is one of the folders or lies below one. Compares whole path components, so
    /// "/Papers/Interviews" does not exclude "/Papers/Interviews 2".
    static func isExcluded(_ path: String, folders: [String]) -> Bool {
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        for f in folders where !f.isEmpty {
            let base = URL(fileURLWithPath: f).standardizedFileURL.path
            if p == base || p.hasPrefix(base.hasSuffix("/") ? base : base + "/") { return true }
        }
        return false
    }
}
