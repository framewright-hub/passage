import Foundation

/// Finds the sentences of a draft that need a source and the passages in the library that could support them.
/// It matches meaning, not truth: a passage that scores high is about the same thing as the sentence, and the student
/// must read it to see whether it really supports the claim. Cosine scores are those of bge-small-en-v1.5.
enum Claims {
    // Scores come from the 20-paper test library with sentences written as hard paraphrases: the right work scored
    // 0.60 to 0.77 (7 of 12 at 0.70 or more), a wrong work 0.55 to 0.66 (none at 0.70 or more). Real sentences that stay
    // closer to the source score higher, so these are cautious.
    /// Minimum cosine for a cited work to count as supporting the sentence.
    static let supportScore: Float = 0.70
    /// Between this and supportScore the passage is possibly about the same thing: the student decides.
    static let weakScore: Float = 0.62
    /// Minimum cosine to suggest a source for a sentence that has none.
    static let suggestScore: Float = 0.68

    struct Sentence: Hashable {
        var text: String            // as written in the draft, with its citations
        var plain: String           // without citations and markup, used for matching
        var keys: [String]          // citation keys in the sentence
    }

    enum Status: String { case supported, weak, noEvidence, unchecked, needsSource, noSourceFound }

    struct Finding: Identifiable {
        var id = UUID()
        var sentence: Sentence
        var status: Status
        /// The best passages: from the cited works for a cited sentence, from the whole library otherwise.
        var evidence: [Hit]
    }

    // MARK: sentences

    private static let abbreviations = ["et al.", "e.g.", "i.e.", "vs.", "cf.", "Fig.", "Figs.", "No.", "Dr.", "Mr.", "Mrs.", "Ms.", "pp.", "p.", "ed.", "eds.", "Inc.", "Ltd.", "U.S.", "v."]
    private static let dot = "\u{2219}"   // stands in for the period of an abbreviation while splitting
    private static let mark = "\u{00A7}\u{00A7}"

    /// The sentences of the body of a draft. Headings, block quotes, lists, tables and the front matter are not sentences.
    static func sentences(in text: String) -> [Sentence] {
        let body = Manuscript.parse(text).body
        var out: [Sentence] = []
        var para: [String] = []
        func flush() {
            let joined = para.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            para = []
            if !joined.isEmpty { out.append(contentsOf: split(joined)) }
        }
        for line in body.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            let isList = t.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil
            if t.hasPrefix("#") || t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("!") || t.hasPrefix("<") || isList {
                flush(); continue
            }
            para.append(t)
        }
        flush()
        return out
    }

    /// Splits a paragraph at ". ", "? " and "! " before a capital, leaving citations, abbreviations and decimals alone.
    static func split(_ paragraph: String) -> [Sentence] {
        var work = paragraph
        // citations in square brackets hide their periods while splitting
        let bracket = try! NSRegularExpression(pattern: #"\[[^\]]*\]"#)
        var saved: [String] = []
        for m in bracket.matches(in: work, range: NSRange(work.startIndex..., in: work)).reversed() {
            let r = Range(m.range, in: work)!
            saved.append(String(work[r]))
            work.replaceSubrange(r, with: "\(mark)\(saved.count - 1)\(mark)")
        }
        for a in abbreviations { work = work.replacingOccurrences(of: a, with: a.replacingOccurrences(of: ".", with: dot)) }
        var parts: [String] = []
        var start = work.startIndex
        let rx = try! NSRegularExpression(pattern: "([.!?])([\"\u{201D})]?)\\s+(?=[\"\u{201C}(]?(?:[A-Z]|\(mark)))")
        for m in rx.matches(in: work, range: NSRange(work.startIndex..., in: work)) {
            let whole = Range(m.range, in: work)!
            let stop = work.index(whole.lowerBound, offsetBy: 1 + m.range(at: 2).length)
            parts.append(String(work[start..<stop]))
            start = whole.upperBound
        }
        if start < work.endIndex { parts.append(String(work[start...])) }
        let ph = try! NSRegularExpression(pattern: "\(mark)(\\d+)\(mark)")
        return parts.compactMap { part in
            var t = part.replacingOccurrences(of: dot, with: ".")
            for m in ph.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
                let idx = Int((t as NSString).substring(with: m.range(at: 1)))!
                t.replaceSubrange(Range(m.range, in: t)!, with: saved[idx])
            }
            t = t.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return nil }
            return Sentence(text: t, plain: plain(t), keys: Manuscript.citedKeys(t))
        }
    }

    /// The sentence without citations, emphasis marks and links, for matching.
    static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\[[^\]]*@[^\]]*\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_`]+"#, with: "", options: .regularExpression)
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static let cues = ["study", "studies", "research", "found", "finding", "shows", "showed", "evidence", "participants", "according",
                               "significant", "increase", "decrease", "associated", "correlat", "results", "suggest",
                               "demonstrat", "reported", "percent", "average", "most ", "many ", "often", "typically", "than "]

    /// A sentence that states something a reader will want a source for: a finding, a number, a comparison.
    static func looksLikeClaim(_ plain: String) -> Bool {
        guard plain.split(separator: " ").count >= 7, !plain.hasSuffix("?") else { return false }
        let l = plain.lowercased()
        if plain.rangeOfCharacter(from: .decimalDigits) != nil && (l.contains("%") || l.contains("percent")) { return true }
        return cues.contains { l.contains($0) }
    }

    /// A sentence worth matching against the library at all: long enough to carry a meaning.
    static func isMatchable(_ plain: String) -> Bool { plain.split(separator: " ").count >= 6 && !plain.hasSuffix("?") }

    // MARK: analysis

    static func analyze(text: String, searcher: Searcher, hasPDF: (String) -> Bool, limit: Int = 3) -> [Finding] {
        var findings: [Finding] = []
        let keyOf = (try? chunkKeys(searcher.store)) ?? [:]
        for s in sentences(in: text) where isMatchable(s.plain) {
            guard let scores = try? searcher.allScores(s.plain), !scores.isEmpty else { continue }
            func top(_ filter: (Int64) -> Bool) -> [(Int64, Double)] {
                scores.filter { filter($0.key) }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    .prefix(limit).map { ($0.key, Double($0.value)) }
            }
            if s.keys.isEmpty {
                let best = top { _ in true }
                guard let first = best.first else { continue }
                if Float(first.1) >= suggestScore {
                    findings.append(Finding(sentence: s, status: .needsSource, evidence: (try? searcher.hits(for: best.filter { Float($0.1) >= suggestScore })) ?? []))
                } else if looksLikeClaim(s.plain) {
                    findings.append(Finding(sentence: s, status: .noSourceFound, evidence: []))
                }
            } else {
                guard s.keys.contains(where: hasPDF) else { findings.append(Finding(sentence: s, status: .unchecked, evidence: [])); continue }
                let cited = Set(s.keys)
                let inCited = top { cited.contains(keyOf[$0] ?? "") }
                let ev = (try? searcher.hits(for: inCited)) ?? []
                let b = Float(inCited.first?.1 ?? 0)
                findings.append(Finding(sentence: s, status: b >= supportScore ? .supported : b >= weakScore ? .weak : .noEvidence, evidence: ev))
            }
        }
        return findings
    }

    static func chunkKeys(_ store: Store) throws -> [Int64: String] {
        let s = try store.db.prepare("SELECT c.id, d.citekey FROM chunks c JOIN docs d ON d.id = c.doc_id")
        var out: [Int64: String] = [:]
        while s.step() { out[s.int(0)] = s.string(1) ?? "" }
        return out
    }

    /// The draft with a citation added before the end punctuation of one sentence: "... in court [@key, p. 5]."
    static func inserting(citation: String, into text: String, after sentence: Sentence) -> String? {
        guard let r = text.range(of: sentence.text) else { return nil }
        var end = r.upperBound
        // the sentence's own final punctuation stays last
        while end > r.lowerBound, ".!?\"\u{201D})".contains(text[text.index(before: end)]) { end = text.index(before: end) }
        var t = text
        t.insert(contentsOf: (t[..<end].hasSuffix(" ") ? "" : " ") + citation, at: end)
        return t
    }
}
