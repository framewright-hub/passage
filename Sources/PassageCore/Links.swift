import Foundation

/// passage:// links, so other apps can open Passage where the student needs it: a note in Obsidian or Word,
/// an event in Calendar, a reminder, or the "Open URLs" action in Shortcuts.
///
///     passage://open?key=smith2021&page=5                  the paper, on the page cited as 5
///     passage://search?q=social%20support                  that search in the main window
///     passage://add-reading?key=smith2021&due=2026-12-20   the paper on the reading list, due date optional
///
/// A link only reads the library or changes the reading list. It never names a file path, deletes or sends anything.
enum PassageLink {
    static let scheme = "passage"

    enum Action: Equatable {
        case open(key: String, page: String?)
        case search(String)
        case addReading(key: String, due: Date?)
    }

    /// nil for a link Passage does not understand.
    static func parse(_ url: URL) -> Action? {
        guard url.scheme?.lowercased() == scheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // passage://open?... has the action as host; passage:open?... has it as path
        let action = (c.host?.isEmpty == false ? c.host! : c.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        func value(_ name: String) -> String? {
            let v = c.queryItems?.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return v?.isEmpty == false ? v : nil
        }
        switch action {
        case "open":
            guard let key = value("key") else { return nil }
            return .open(key: key, page: value("page"))
        case "search":
            guard let q = value("q") else { return nil }
            return .search(String(q.prefix(500)))
        case "add-reading":
            guard let key = value("key") else { return nil }
            let due = value("due").flatMap(day)
            if value("due") != nil && due == nil { return nil }   // a due date that is not YYYY-MM-DD is refused, not ignored
            return .addReading(key: key, due: due)
        default:
            return nil
        }
    }

    static func open(key: String, page: String? = nil) -> URL {
        make("open", [("key", key), ("page", page)])
    }

    static func search(_ query: String) -> URL { make("search", [("q", query)]) }

    static func addReading(key: String, due: Date? = nil) -> URL {
        make("add-reading", [("key", key), ("due", due.map(dayString))])
    }

    private static func make(_ action: String, _ items: [(String, String?)]) -> URL {
        var c = URLComponents()
        c.scheme = scheme; c.host = action
        c.queryItems = items.compactMap { name, v in v.map { URLQueryItem(name: name, value: $0) } }
        return c.url!
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        return f
    }()

    static func day(_ s: String) -> Date? {
        guard s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil, let d = dayFormat.date(from: s) else { return nil }
        return dayFormat.string(from: d) == s ? d : nil   // 2026-02-30 is refused
    }

    static func dayString(_ d: Date) -> String { dayFormat.string(from: d) }

    /// The page index for a page as the student cites it. Printed page labels win ("5" may be the 13th page of a
    /// journal reprint); without a label, a number counts pages from 1.
    static func pageIndex(for page: String, labels: [(label: String?, index: Int?)]) -> Int? {
        if let hit = labels.first(where: { $0.label == page && $0.index != nil }) { return hit.index }
        if let n = Int(page), n >= 1 { return n - 1 }
        return nil
    }
}
