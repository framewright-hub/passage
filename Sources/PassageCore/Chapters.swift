import Foundation

/// A key for a highlight that survives re-reading the library (passage ids change when a paper is indexed again).
enum HitKey {
    static func stable(_ h: Hit) -> String { stable(citekey: h.citekey, page: h.pageLabel, text: h.text) }

    static func stable(citekey: String, page: String?, text: String) -> String {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(10).joined(separator: " ")
        return citekey + "|" + (page ?? "") + "|" + words
    }
}

/// The chapters of the student's thesis and the highlights filed under them (chapters.json).
struct ChapterBook: Codable, Equatable {
    struct Chapter: Codable, Equatable, Identifiable, Hashable { var id: String; var name: String }
    var chapters: [Chapter] = []
    /// highlight key (HitKey.stable) -> chapter id
    var filed: [String: String] = [:]

    mutating func add(_ name: String) -> Chapter? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !chapters.contains(where: { $0.name.lowercased() == n.lowercased() }) else { return nil }
        let c = Chapter(id: UUID().uuidString, name: n)
        chapters.append(c)
        return c
    }

    mutating func remove(_ id: String) {
        chapters.removeAll { $0.id == id }
        filed = filed.filter { $0.value != id }
    }

    mutating func file(_ h: Hit, under id: String?) {
        let k = HitKey.stable(h)
        if let id, chapters.contains(where: { $0.id == id }) { filed[k] = id } else { filed[k] = nil }
    }

    func chapter(of h: Hit) -> Chapter? { filed[HitKey.stable(h)].flatMap { id in chapters.first { $0.id == id } } }

    func hits(in id: String, from all: [Hit]) -> [Hit] { all.filter { filed[HitKey.stable($0)] == id } }

    /// A chapter's highlights as Markdown for a draft: each quotation with its citation, grouped by work, comments below.
    func markdown(chapter: Chapter, hits: [Hit], citation: (Hit) -> String) -> String {
        var out = "## \(chapter.name)\n"
        var order: [String] = []
        var byWork: [String: [Hit]] = [:]
        for h in hits { if byWork[h.title] == nil { order.append(h.title) }; byWork[h.title, default: []].append(h) }
        for t in order {
            out += "\n"
            for h in byWork[t]!.sorted(by: { ($0.pageIndex ?? 0) < ($1.pageIndex ?? 0) }) {
                out += "> \(h.text.replacingOccurrences(of: "\n", with: " ")) \(citation(h))\n"
                if let c = h.comment, !c.isEmpty { out += "\n*My note:* \(c)\n" }
                out += "\n"
            }
        }
        return out
    }
}

/// Which highlights to bring back today: the ones not seen for the longest time, a few each day, the same all day.
enum Resurface {
    /// `seen` maps a highlight key to the day it was last shown ("2026-12-08"). Never shown comes first; among equals
    /// the order changes from day to day, so the same few do not return.
    static func pick(keys: [String], seen: [String: String], day: String, count: Int) -> [String] {
        func rank(_ k: String) -> (String, UInt64) { (seen[k] ?? "", fnv(day + k)) }
        return Array(keys.sorted { rank($0) < rank($1) }.prefix(count))
    }

    static func fnv(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}
