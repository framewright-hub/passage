import Foundation

/// A short reading of one passage or highlight: what it says, in a form that can be stored and exported.
/// Filled by the on-device model; this type and its helpers carry no model code, so they are testable anywhere.
struct PassageDigest: Codable, Equatable, Sendable {
    var summary: String
    var thesis: String
    var method: String
    var results: String
    var tags: [String]

    init(summary: String, thesis: String, method: String, results: String, tags: [String]) {
        self.summary = summary; self.thesis = thesis; self.method = method; self.results = results; self.tags = tags
    }

    static let notStated = "Not stated in this passage"

    /// Tags as short lowercase phrases, no duplicates, at most five.
    static func cleanTags(_ raw: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for t in raw {
            var s = t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "#.,;:")))
            s = s.lowercased()
            guard !s.isEmpty, s.count <= 40, !seen.contains(s) else { continue }
            seen.insert(s); out.append(s)
            if out.count == 5 { break }
        }
        return out
    }

    /// True when a field carries real content rather than the placeholder.
    static func isStated(_ field: String) -> Bool {
        let f = field.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !f.isEmpty && !f.hasPrefix("not stated") && !f.hasPrefix("not reported")
    }
}

/// Remembers digests per passage so the model runs once. Stored beside the other per-user files.
final class DigestBook: @unchecked Sendable {
    private var items: [String: PassageDigest]
    private let url: URL?
    private let lock = NSLock()

    init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let d = try? JSONDecoder().decode([String: PassageDigest].self, from: data) { items = d } else { items = [:] }
    }

    func digest(for key: String) -> PassageDigest? { lock.lock(); defer { lock.unlock() }; return items[key] }

    func set(_ d: PassageDigest, for key: String) {
        lock.lock(); items[key] = d; let snapshot = items; lock.unlock()
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func remove(keys: [String]) {
        lock.lock(); for k in keys { items[k] = nil }; let snapshot = items; lock.unlock()
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    var all: [String: PassageDigest] { lock.lock(); defer { lock.unlock() }; return items }
}
