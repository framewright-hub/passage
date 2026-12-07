import Foundation

/// What the Mac and the iPad share about drafts (spec/drafts.md): Markdown files in a folder, paper details in the
/// front matter, Pandoc citations in the text. Rendering is in Manuscript, the hand-in check in Checker.
enum DraftText {
    struct Item: Identifiable, Hashable { var url: URL; var title: String; var modified: Date; var id: URL { url } }

    /// The Markdown files in a folder, the most recently changed first; the title comes from the front matter.
    static func list(in folder: URL) -> [Item] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { ["md", "markdown"].contains($0.pathExtension.lowercased()) }.map { u in
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let body = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            return Item(url: u, title: Manuscript.parse(body).meta["title"] ?? u.deletingPathExtension().lastPathComponent, modified: m)
        }.sorted { $0.modified > $1.modified }
    }

    /// A new draft: the paper details of an APA 7 student paper, a word goal and a deadline in 30 days.
    static func template(today: Date = Date(), hint: String) -> String {
        """
        ---
        title: Untitled Paper
        author: Your Name
        affiliation: Department of Psychology, Your University
        course: Course Number: Course Name
        instructor: Dr. Instructor Name
        date: \(today.formatted(date: .long, time: .omitted))
        target: 5000
        deadline: \(isoDate(Calendar.current.date(byAdding: .day, value: 30, to: today)!))
        ---

        # Untitled Paper

        \(hint)

        """
    }

    /// Writes a new draft as Untitled.md, Untitled 2.md and so on; returns its file.
    static func create(in folder: URL, hint: String) -> URL? {
        var n = 1
        var url = folder.appendingPathComponent("Untitled.md")
        while FileManager.default.fileExists(atPath: url.path) { n += 1; url = folder.appendingPathComponent("Untitled \(n).md") }
        return (try? template(hint: hint).write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
    }

    static func isoDate(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: d)
    }

    /// The sample drafts carry {{today}} and {{in:14}} so their dates are always current.
    static func fillSample(_ text: String, today: Date = Date()) -> String {
        var out = text.replacingOccurrences(of: "{{today}}", with: today.formatted(date: .long, time: .omitted))
        let re = try! NSRegularExpression(pattern: #"\{\{in:(\d+)\}\}"#)
        for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            let n = Int((out as NSString).substring(with: m.range(at: 1))) ?? 14
            out = (out as NSString).replacingCharacters(in: m.range, with: isoDate(Calendar.current.date(byAdding: .day, value: n, to: today)!))
        }
        return out
    }

    /// Words of the body, without headings and citations.
    static func wordCount(_ text: String) -> Int {
        Manuscript.parse(text).body.split(whereSeparator: { $0.isWhitespace }).filter { !$0.hasPrefix("#") && !$0.hasPrefix("[@") }.count
    }

    /// Word goal and due date from the front matter: `target: 6000`, `deadline: 2027-01-15`.
    static func target(_ text: String) -> Int? { Manuscript.parse(text).meta["target"].flatMap { Int($0.filter(\.isNumber)) } }

    static func deadline(_ text: String) -> Date? {
        guard let d = Manuscript.parse(text).meta["deadline"] else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: d)
    }

    static func daysLeft(_ deadline: Date?, today: Date = Date()) -> Int? {
        deadline.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: today), to: $0).day ?? 0 }
    }

    static func dueText(_ days: Int) -> String {
        days > 1 ? "\(days) days left" : days == 1 ? "due tomorrow" : days == 0 ? "due today" : "\(-days) days late"
    }

    /// Text added at the end of a draft, a blank line before it.
    static func appending(_ s: String, to text: String) -> String {
        text + (text.hasSuffix("\n") ? "\n" : "\n\n") + s.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Every place `anchor` is in `text`. A citation key (@smith2020) matches only the whole key, not the start of a longer one.
    static func occurrences(of anchor: String, in text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        guard !anchor.isEmpty else { return out }
        let wholeKey = anchor.hasPrefix("@") && (anchor.last.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false)
        var from = 0
        while from < ns.length {
            let r = ns.range(of: anchor, options: .literal, range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound { break }
            from = r.location + max(r.length, 1)
            if wholeKey, NSMaxRange(r) < ns.length, let c = Unicode.Scalar(ns.character(at: NSMaxRange(r))),
               CharacterSet.alphanumerics.contains(c) || c == "_" || c == ":" { continue }
            out.append(r)
        }
        return out
    }

    /// Markdown text for a passage: short quotes inline, 40 words or more as a block quote (APA 7, 8.27).
    static func quote(_ h: Hit) -> String {
        let cite = cite(h)
        let t = h.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Extract.wordCount(t) >= 40 { return "\n\n> \(t) \(cite)\n\n" }
        var body = t; var end = "."
        if let last = body.last, ".!?".contains(last) { end = last == "." ? "." : String(last); body.removeLast() }
        return end == "." ? "\u{201C}\(body)\u{201D} \(cite)." : "\u{201C}\(body)\(end)\u{201D} \(cite)."
    }

    static func cite(_ h: Hit) -> String { "[@\(h.citekey)" + (h.pageLabel.map { ", p. \($0)" } ?? "") + "]" }

    /// Where a new citation goes when the cursor is at `location` (UTF-16): a cursor inside a bracketed citation
    /// (`[@key, p. 4]`) or inside a bare key (`@key`) moves to just after it, so one citation is never split by another.
    static func insertionPoint(in text: String, at location: Int) -> Int {
        let ns = text as NSString
        let loc = min(max(location, 0), ns.length)
        // bracketed citation: the nearest "[" before the cursor with no "]" between, holding an "@", closed after the cursor
        let before = ns.substring(to: loc)
        if let open = before.range(of: "[", options: .backwards),
           !before[open.upperBound...].contains("]"), !before[open.upperBound...].contains("\n") {
            let close = ns.range(of: "]", options: [], range: NSRange(location: loc, length: ns.length - loc))
            if close.location != NSNotFound {
                let inner = ns.substring(with: NSRange(location: NSRange(open, in: before).location + 1,
                                                       length: close.location - NSRange(open, in: before).location - 1))
                if inner.contains("@"), !inner.contains("\n") { return close.location + 1 }
            }
        }
        // bare key: walk back over key characters to an "@", then forward to the end of the key
        func isKey(_ c: unichar) -> Bool {
            guard let s = Unicode.Scalar(c) else { return false }
            return CharacterSet.alphanumerics.contains(s) || "_:.-".unicodeScalars.contains(s)
        }
        var i = loc
        while i > 0, isKey(ns.character(at: i - 1)) { i -= 1 }
        if i > 0, ns.character(at: i - 1) == 0x40, i < loc || (loc < ns.length && isKey(ns.character(at: loc))) {
            var j = loc
            while j < ns.length, isKey(ns.character(at: j)) { j += 1 }
            // a key does not end in a full stop: "@smith2021." keeps the stop after the citation
            while j > loc, ns.character(at: j - 1) == 0x2E { j -= 1 }
            return j
        }
        return loc
    }

    /// One finding as `passage check` prints it; the golden test compares these lines across platforms.
    static func line(_ i: CheckItem) -> String {
        (["OK  ", "WARN", "FIX "][i.level.rawValue] + " " + i.title + " | " + i.detail + (i.anchor.map { " | at: \($0)" } ?? ""))
            .trimmingCharacters(in: .whitespaces)
    }
}
