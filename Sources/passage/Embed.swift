import Foundation
import NaturalLanguage
import Accelerate

/// Turns text into L2-normalised vectors. Two engines:
///  - "bge": bge-small-en-v1.5 run on Accelerate (one vector per passage, query instruction prefix)
///  - "apple": macOS built-in sentence embedding (one vector per sentence), kept for comparison
final class Embedder: @unchecked Sendable {
    let name: String
    let dim: Int
    private let bert: BertModel?
    private let tokenizer: WordPiece?
    private var pool: [NLEmbedding] = []
    private let lock = NSLock()
    static let bgeQueryPrefix = "Represent this sentence for searching relevant passages: "

    init(model: String) throws {
        if model == "apple" {
            name = "apple"; dim = 512; bert = nil; tokenizer = nil
        } else {
            let dir = URL(fileURLWithPath: (model as NSString).expandingTildeInPath)
            bert = try BertModel(dir: dir)
            tokenizer = try WordPiece(tokenizerJSON: dir.appendingPathComponent("tokenizer.json"))
            name = "bge:" + dir.lastPathComponent
            dim = bert!.hidden
        }
    }

    static func normalize(_ d: [Double]) -> [Float] {
        var f = d.map(Float.init)
        var norm: Float = 0
        vDSP_svesq(f, 1, &norm, vDSP_Length(f.count))
        norm = sqrt(norm)
        if norm > 0 { vDSP_vsdiv(f, 1, &norm, &f, 1, vDSP_Length(f.count)) }
        return f
    }

    private func takeApple() -> NLEmbedding {
        lock.lock(); defer { lock.unlock() }
        if let e = pool.popLast() { return e }
        guard let e = NLEmbedding.sentenceEmbedding(for: .english) else {
            fatalError("Apple sentence embedding for English is not available on this Mac")
        }
        return e
    }
    private func giveApple(_ e: NLEmbedding) { lock.lock(); pool.append(e); lock.unlock() }

    /// The texts that get one vector each for a passage.
    func units(_ chunk: Chunk) -> [String] {
        if bert != nil { return [chunk.text + (chunk.comment.map { " " + $0 } ?? "")] }
        return chunk.sentences
    }

    func vector(_ text: String, isQuery: Bool = false) -> [Float]? {
        if let bert, let tokenizer {
            return bert.embed(tokenizer.encode(isQuery ? Embedder.bgeQueryPrefix + text : text))
        }
        let e = takeApple(); defer { giveApple(e) }
        let words = text.split(separator: " ")
        let input = words.count > 60 ? words.prefix(60).joined(separator: " ") : text
        guard let v = e.vector(for: input) else { return nil }
        return Embedder.normalize(v)
    }

    /// Embeds every unit of every chunk, spread over the CPU cores.
    func embed(_ chunks: [Chunk]) -> [[[Float]]] {
        var out = [[[Float]]](repeating: [], count: chunks.count)
        let outLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: chunks.count) { i in
            let vs = self.units(chunks[i]).compactMap { self.vector($0) }
            outLock.lock(); out[i] = vs; outLock.unlock()
        }
        return out
    }
}
