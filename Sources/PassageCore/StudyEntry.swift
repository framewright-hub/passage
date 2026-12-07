import Foundation

/// What the student records about one paper: reading status and due date, and its row in the literature matrix.
/// Stored in study.json by citation key (spec/study.md); shared by the Mac and the iPad app.
struct StudyEntry: Codable, Hashable {
    var status: String = "none"          // none, toRead, reading, done
    var due: Date?
    var sample = ""
    var method = ""
    var findings = ""
    var notes = ""
    var aiFilled = false                 // true until the student edits the row
}

/// Reading plan helpers without UI: reading and writing study.json, the sample library's plan, due dates.
enum StudyBook {
    static func load(_ url: URL) -> [String: StudyEntry] {
        guard let d = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: StudyEntry].self, from: d)) ?? [:]
    }

    static func save(_ entries: [String: StudyEntry], to url: URL) {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url, options: .atomic) }
    }

    /// The sample library's plan (sample/source/study.json): due dates are given as days from today.
    static func seeds(from url: URL, today: Date = Date()) -> [String: StudyEntry] {
        struct Seed: Decodable { var status: String?; var dueInDays: Int?; var sample: String?; var method: String?; var findings: String? }
        guard let data = try? Data(contentsOf: url), let seeds = try? JSONDecoder().decode([String: Seed].self, from: data) else { return [:] }
        let start = Calendar.current.startOfDay(for: today)
        return seeds.mapValues { s in
            var e = StudyEntry()
            e.status = s.status ?? "none"
            e.due = s.dueInDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
            e.sample = s.sample ?? ""; e.method = s.method ?? ""; e.findings = s.findings ?? ""
            return e
        }
    }

    /// Whole days from today to the due date: negative when it is late.
    static func daysLeft(_ due: Date, today: Date = Date()) -> Int {
        let c = Calendar.current
        return c.dateComponents([.day], from: c.startOfDay(for: today), to: c.startOfDay(for: due)).day ?? 0
    }

    static func isOverdue(_ e: StudyEntry, today: Date = Date()) -> Bool {
        e.status != "done" && (e.due.map { daysLeft($0, today: today) < 0 } ?? false)
    }

    /// "1 day late", "due today", "5 days left"
    static func dueText(_ due: Date, today: Date = Date()) -> String {
        let n = daysLeft(due, today: today)
        switch n {
        case ..<(-1): return "\(-n) days late"
        case -1: return "1 day late"
        case 0: return "due today"
        case 1: return "1 day left"
        default: return "\(n) days left"
        }
    }

    static let statuses: [(id: String, name: String)] = [("none", "Not planned"), ("toRead", "To read"), ("reading", "Reading"), ("done", "Done")]
    static func statusName(_ s: String) -> String { statuses.first { $0.id == s }?.name ?? "Not planned" }

    /// The literature matrix as CSV, the Mac's columns.
    static func csv(_ rows: [(citation: String, title: String, year: String, entry: StudyEntry)]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["Citation,Title,Year,Sample,Method,Findings,Notes,Status"]
        for r in rows {
            let e = r.entry
            lines.append([r.citation, r.title, r.year, e.sample, e.method, e.findings, e.notes, e.status].map(q).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
