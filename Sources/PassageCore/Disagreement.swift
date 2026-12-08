import Foundation
import Accelerate

/// Pairs of passages from different works that talk about the same thing in opposite terms (one says an effect was
/// found, the other that it was not; one says higher, the other lower). It compares wording, not findings: a pair is
/// a place to read both sources, never a verdict that they disagree.
enum Disagreement {
    struct Pair: Identifiable {
        var id = UUID()
        var a: Hit
        var b: Hit
        var similarity: Float
        var reason: String
    }

    /// Minimum cosine between the two passages: they have to be about the same thing.
    static let sameTopic: Float = 0.78

    private static let negations = ["not", "no", "never", "neither", "nor", "cannot", "without", "fail", "failed", "fails", "unable",
                                    "lack", "lacked", "lacks", "absence", "null", "nonsignificant", "insignificant", "unsupported", "contrary"]
    private static let up = ["increase", "increased", "increases", "higher", "more", "greater", "improve", "improved", "improves", "better",
                             "rise", "rose", "gain", "stronger", "positive", "positively", "benefit", "benefits", "enhance", "enhanced"]
    private static let down = ["decrease", "decreased", "decreases", "lower", "less", "fewer", "reduce", "reduced", "reduces", "worse",
                               "decline", "declined", "drop", "dropped", "weaker", "negative", "negatively", "harm", "impair", "impaired"]

    private static func words(_ t: String) -> [String] {
        t.lowercased().replacingOccurrences(of: "n't", with: " not").split(whereSeparator: { !$0.isLetter }).map(String.init)
    }

    /// Whether the text is mostly negative (an odd number of negations) and which way it points (+ up, - down).
    static func polarity(_ text: String) -> (negated: Bool, direction: Int) {
        let w = words(text)
        let neg = w.filter { negations.contains($0) }.count
        let dir = w.filter { up.contains($0) }.count - w.filter { down.contains($0) }.count
        return (neg % 2 == 1, dir)
    }

    /// Why two passages look opposed, or nil.
    static func opposed(_ x: String, _ y: String) -> String? {
        let p = polarity(x), q = polarity(y)
        if p.direction != 0, q.direction != 0, (p.direction > 0) != (q.direction > 0) { return p.direction > 0 ? "one reports more or better, the other less or worse" : "one reports less or worse, the other more or better" }
        if p.negated != q.negated { return "one says something is not the case, the other says it is" }
        return nil
    }

    /// `hits` are search results for one question; passages of the same work are never paired.
    static func find(in hits: [Hit], vectorOf: (String) -> [Float]?, limit: Int = 5) -> [Pair] {
        let pool = Array(hits.filter { $0.kind == "text" && !$0.citekey.hasPrefix("note:") }.prefix(14))
        let vecs = pool.map { vectorOf($0.text) }
        var pairs: [Pair] = []
        for i in 0..<pool.count {
            for j in (i + 1)..<max(pool.count, i + 1) where pool[i].path != pool[j].path {
                guard let u = vecs[i], let v = vecs[j], u.count == v.count else { continue }
                let nu = vDSP.sum(vDSP.multiply(u, u)).squareRoot(), nv = vDSP.sum(vDSP.multiply(v, v)).squareRoot()
                guard nu > 0, nv > 0 else { continue }
                let sim = vDSP.dot(u, v) / (nu * nv)
                guard sim >= sameTopic, let why = opposed(pool[i].text, pool[j].text) else { continue }
                pairs.append(Pair(a: pool[i], b: pool[j], similarity: sim, reason: why))
            }
        }
        return Array(pairs.sorted { $0.similarity > $1.similarity }.prefix(limit))
    }
}
