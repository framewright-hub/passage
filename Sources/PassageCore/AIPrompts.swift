import Foundation

/// What the AI helper sends and how its answers are read, the same on every platform (spec/ai.md). The helper only
/// ever sees passages that search found, numbered, and must cite them by number.
enum AIPrompts {
    // MARK: Ask Your Library

    static let ask = """
    You help a PhD student find what their own reading says. You get numbered passages from the student's \
    library and a question. Answer only from those passages. After every claim, cite the passage number in \
    square brackets, like [2] or [1][3]. If the passages do not answer the question, say so plainly and say \
    what is missing; never fill gaps from general knowledge. Quote short phrases exactly when wording matters. \
    Write in plain academic English, at most 250 words, no headings.
    """

    /// How many passages go with a question; the on-device model has a small context window.
    static func askLimit(onDevice: Bool) -> Int { onDevice ? 5 : 8 }

    static func askPrompt(question: String, sources: [AskSource]) -> String {
        let block = sources.map { "[\($0.n)] \($0.title), \($0.citation)\n\($0.text)" }.joined(separator: "\n\n")
        return "Passages:\n\n\(block)\n\nQuestion: \(question)"
    }

    /// The passage numbers an answer cites, in order of first use: [2], [1][3].
    static func cited(in answer: String) -> [Int] {
        let re = try! NSRegularExpression(pattern: #"\[(\d{1,2})\]"#)
        var out: [Int] = []
        for m in re.matches(in: answer, range: NSRange(answer.startIndex..., in: answer)) {
            if let n = Int((answer as NSString).substring(with: m.range(at: 1))), !out.contains(n) { out.append(n) }
        }
        return out
    }

    // MARK: Literature matrix

    static let matrix = """
    You fill one row of a literature review matrix for a PhD student. You get numbered passages from one paper. \
    Reply with JSON only: {"sample": "...", "method": "...", "findings": "..."}. Each value at most 35 words, \
    taken only from the passages, ending with the passage numbers used, like [2][5]. sample: who and how many \
    (participants, cases, documents or data set). method: design and measures. findings: main results. \
    If a value is not in the passages, write "Not reported in the indexed text".
    """

    /// The first four passages (title, abstract) and the ten most likely to describe sample, method and results.
    static func matrixPassages(_ passages: [Hit]) -> [Hit] {
        let text = passages.filter { $0.kind == "text" }
        let cues = ["participant", "sample", "n =", "recruited", "respondents", "data set", "dataset", "corpus",
                    "method", "design", "procedure", "measure", "we used", "experiment",
                    "result", "found", "significant", "show that", "we find", "conclude"]
        func score(_ t: String) -> Int { let l = t.lowercased(); return cues.filter { l.contains($0) }.count }
        var chosen = Array(text.prefix(4))
        for h in text.dropFirst(4).sorted(by: { score($0.text) > score($1.text) }).prefix(10) { chosen.append(h) }
        return chosen
    }

    static func matrixPrompt(title: String, passages: [Hit]) -> String {
        let block = passages.enumerated().map { "[\($0 + 1)] (page \($1.pageLabel ?? "?")) \($1.text)" }.joined(separator: "\n\n")
        return "Paper: \(title)\n\nPassages:\n\n\(block)"
    }

    /// The row from the model's reply; empty when no JSON object with those fields could be read.
    static func parseMatrix(_ raw: String) -> [String: String] {
        let json = raw.firstIndex(of: "{").flatMap { a in raw.lastIndex(of: "}").map { String(raw[a...$0]) } } ?? ""
        let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        var out: [String: String] = [:]
        for k in ["sample", "method", "findings"] { if let v = o[k] as? String { out[k] = v } }
        return out
    }
}

/// One question to the library and its answer, kept so it can be read again.
struct AskRecord: Identifiable, Codable {
    var id = UUID()
    var question: String
    var answer: String
    var sources: [AskSource]
    var provider: String
    var date: Date
}

struct AskSource: Codable, Hashable {
    var n: Int
    var title: String
    var citation: String
    var text: String
    var path: String
    var pageIndex: Int?
}
