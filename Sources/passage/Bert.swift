import Foundation
import Accelerate

/// BERT WordPiece tokenizer matching Hugging Face's BertNormalizer + BertPreTokenizer
/// (lowercase, accents stripped, punctuation split off, "##" continuation pieces).
final class WordPiece {
    let vocab: [String: Int32]
    let cls: Int32, sep: Int32, unk: Int32
    let maxLen: Int

    init(tokenizerJSON url: URL, maxLen: Int = 256) throws {
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        guard let model = obj?["model"] as? [String: Any], let v = model["vocab"] as? [String: Int] else {
            throw SQLiteError(description: "tokenizer.json has no WordPiece vocab")
        }
        vocab = v.mapValues { Int32($0) }
        cls = vocab["[CLS]"] ?? 101; sep = vocab["[SEP]"] ?? 102; unk = vocab["[UNK]"] ?? 100
        self.maxLen = maxLen
    }

    private static func isPunct(_ u: Unicode.Scalar) -> Bool {
        let c = u.value
        if (33...47).contains(c) || (58...64).contains(c) || (91...96).contains(c) || (123...126).contains(c) { return true }
        switch u.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }

    private static func isCJK(_ u: Unicode.Scalar) -> Bool {
        let c = u.value
        return (0x4E00...0x9FFF).contains(c) || (0x3400...0x4DBF).contains(c) || (0x20000...0x2A6DF).contains(c)
            || (0x2A700...0x2B73F).contains(c) || (0x2B740...0x2B81F).contains(c) || (0x2B820...0x2CEAF).contains(c)
            || (0xF900...0xFAFF).contains(c) || (0x2F800...0x2FA1F).contains(c)
    }

    /// Normalises and splits into words and single punctuation marks.
    func basicTokens(_ text: String) -> [String] {
        var words: [String] = []
        var cur = String.UnicodeScalarView()
        func flush() { if !cur.isEmpty { words.append(String(cur)); cur = String.UnicodeScalarView() } }
        let lowered = text.lowercased().decomposedStringWithCanonicalMapping
        for u in lowered.unicodeScalars {
            if u.value == 0 || u.value == 0xFFFD { continue }
            if u.properties.generalCategory == .nonspacingMark { continue }          // accents
            if u.properties.isWhitespace || u == "\t" || u == "\n" || u == "\r" { flush(); continue }
            if u.properties.generalCategory == .control || u.properties.generalCategory == .format { continue }
            if WordPiece.isPunct(u) || WordPiece.isCJK(u) { flush(); words.append(String(u)); continue }
            cur.append(u)
        }
        flush()
        return words
    }

    func encode(_ text: String) -> [Int32] {
        var ids: [Int32] = [cls]
        outer: for word in basicTokens(text) {
            let chars = Array(word)
            if chars.count > 100 { ids.append(unk); if ids.count >= maxLen - 1 { break } else { continue } }
            var pieces: [Int32] = []
            var start = 0
            while start < chars.count {
                var end = chars.count
                var found: Int32?
                while start < end {
                    let sub = (start > 0 ? "##" : "") + String(chars[start..<end])
                    if let id = vocab[sub] { found = id; break }
                    end -= 1
                }
                guard let id = found else { pieces = [unk]; break }
                pieces.append(id); start = end
            }
            for p in pieces {
                if ids.count >= maxLen - 1 { break outer }
                ids.append(p)
            }
        }
        ids.append(sep)
        return ids
    }
}

/// A 12-layer BERT encoder (bge-small-en-v1.5 shape: 384 hidden, 12 heads, 1536 FFN) on Accelerate.
/// Weights come from weights.bin / weights.json written by tools/export_weights.py.
final class BertModel {
    let hidden: Int, heads: Int, layers: Int, ffn: Int
    private let base: UnsafeMutableRawPointer
    private let mappedSize: Int
    private var index: [String: (offset: Int, count: Int)] = [:]

    init(dir: URL) throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("weights.json"))) as? [String: [String: Any]] ?? [:]
        for (k, v) in json {
            index[k] = ((v["offset"] as? Int) ?? 0, (v["count"] as? Int) ?? 0)
        }
        let path = dir.appendingPathComponent("weights.bin").path
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw SQLiteError(description: "cannot open \(path)") }
        defer { close(fd) }
        var st = stat()
        fstat(fd, &st)
        mappedSize = Int(st.st_size)
        guard let p = mmap(nil, mappedSize, PROT_READ, MAP_PRIVATE, fd, 0), p != MAP_FAILED else {
            throw SQLiteError(description: "cannot map \(path)")
        }
        base = p
        hidden = (json["embeddings.LayerNorm.weight"]?["count"] as? Int) ?? 384
        ffn = (json["encoder.layer.0.intermediate.dense.bias"]?["count"] as? Int) ?? 1536
        layers = (0..<64).filter { json["encoder.layer.\($0).output.dense.bias"] != nil }.count
        heads = hidden / 32
        guard layers > 0, index["embeddings.word_embeddings.weight"] != nil, hidden >= 32, hidden % 32 == 0, ffn > 0 else {
            munmap(p, mappedSize)
            throw SQLiteError(description: "weights.json does not look like a BERT encoder")
        }
        // a damaged or mismatched weights.json must not make the model read outside the mapped file
        for (name, e) in index where e.offset < 0 || e.count < 0 || e.count > mappedSize / 4 || e.offset > mappedSize - e.count * 4 {
            munmap(p, mappedSize)
            throw SQLiteError(description: "weights.json names data outside weights.bin (\(name))")
        }
    }

    deinit { munmap(base, mappedSize) }

    private func w(_ name: String) -> UnsafePointer<Float> {
        guard let e = index[name] else { fatalError("missing weight \(name)") }
        return UnsafePointer(base.advanced(by: e.offset).assumingMemoryBound(to: Float.self))
    }

    /// y[L x out] = x[L x in] * W[in x out] + b
    private func linear(_ x: UnsafePointer<Float>, _ L: Int, _ inDim: Int, _ outDim: Int,
                        _ wName: String, _ bName: String, _ y: UnsafeMutablePointer<Float>) {
        let b = w(bName)
        for r in 0..<L { (y + r * outDim).update(from: b, count: outDim) }
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(L), Int32(outDim), Int32(inDim),
                    1, x, Int32(inDim), w(wName), Int32(outDim), 1, y, Int32(outDim))
    }

    private func layerNorm(_ x: UnsafeMutablePointer<Float>, _ L: Int, _ gName: String, _ bName: String) {
        let g = w(gName), b = w(bName), n = vDSP_Length(hidden)
        for r in 0..<L {
            let row = x + r * hidden
            var mean: Float = 0, meanSq: Float = 0
            vDSP_meanv(row, 1, &mean, n)
            vDSP_measqv(row, 1, &meanSq, n)
            let inv = 1 / sqrt(max(meanSq - mean * mean, 0) + 1e-12)
            for i in 0..<hidden { row[i] = (row[i] - mean) * inv * g[i] + b[i] }
        }
    }

    private func addInPlace(_ x: inout [Float], _ y: [Float]) {
        let n = vDSP_Length(x.count)
        x.withUnsafeMutableBufferPointer { xp in vDSP_vadd(xp.baseAddress!, 1, y, 1, xp.baseAddress!, 1, n) }
    }

    /// Returns the L2-normalised [CLS] vector.
    func embed(_ ids: [Int32]) -> [Float] {
        let L = ids.count, H = hidden, dh = H / heads
        var x = [Float](repeating: 0, count: L * H)
        var q = x, k = x, v = x, ctx = x, tmp = x
        var inter = [Float](repeating: 0, count: L * ffn)
        var scores = [Float](repeating: 0, count: L * L)
        let wordE = w("embeddings.word_embeddings.weight"), posE = w("embeddings.position_embeddings.weight")
        let typeE = w("embeddings.token_type_embeddings.weight")
        for (t, id) in ids.enumerated() {
            for i in 0..<H { x[t * H + i] = wordE[Int(id) * H + i] + posE[t * H + i] + typeE[i] }
        }
        x.withUnsafeMutableBufferPointer { layerNorm($0.baseAddress!, L, "embeddings.LayerNorm.weight", "embeddings.LayerNorm.bias") }
        let scale = 1 / sqrt(Float(dh))
        for l in 0..<layers {
            let p = "encoder.layer.\(l)."
            x.withUnsafeBufferPointer { xp in
                linear(xp.baseAddress!, L, H, H, p + "attention.self.query.wT", p + "attention.self.query.bias", &q)
                linear(xp.baseAddress!, L, H, H, p + "attention.self.key.wT", p + "attention.self.key.bias", &k)
                linear(xp.baseAddress!, L, H, H, p + "attention.self.value.wT", p + "attention.self.value.bias", &v)
            }
            for h in 0..<heads {
                let off = h * dh
                q.withUnsafeBufferPointer { qp in k.withUnsafeBufferPointer { kp in
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(L), Int32(L), Int32(dh),
                                scale, qp.baseAddress! + off, Int32(H), kp.baseAddress! + off, Int32(H), 0, &scores, Int32(L))
                } }
                for r in 0..<L {   // softmax per row
                    scores.withUnsafeMutableBufferPointer { sp in
                        let row = sp.baseAddress! + r * L
                        var mx: Float = 0
                        vDSP_maxv(row, 1, &mx, vDSP_Length(L))
                        var neg = -mx
                        vDSP_vsadd(row, 1, &neg, row, 1, vDSP_Length(L))
                        var n = Int32(L)
                        vvexpf(row, row, &n)
                        var sum: Float = 0
                        vDSP_sve(row, 1, &sum, vDSP_Length(L))
                        vDSP_vsdiv(row, 1, &sum, row, 1, vDSP_Length(L))
                    }
                }
                v.withUnsafeBufferPointer { vp in ctx.withUnsafeMutableBufferPointer { cp in
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(L), Int32(dh), Int32(L),
                                1, scores, Int32(L), vp.baseAddress! + off, Int32(H), 0, cp.baseAddress! + off, Int32(H))
                } }
            }
            ctx.withUnsafeBufferPointer { linear($0.baseAddress!, L, H, H, p + "attention.output.dense.wT", p + "attention.output.dense.bias", &tmp) }
            addInPlace(&x, tmp)
            x.withUnsafeMutableBufferPointer { layerNorm($0.baseAddress!, L, p + "attention.output.LayerNorm.weight", p + "attention.output.LayerNorm.bias") }
            x.withUnsafeBufferPointer { linear($0.baseAddress!, L, H, ffn, p + "intermediate.dense.wT", p + "intermediate.dense.bias", &inter) }
            for i in 0..<inter.count {   // exact GELU
                let z = inter[i]
                inter[i] = 0.5 * z * (1 + erff(z * 0.70710678))
            }
            inter.withUnsafeBufferPointer { linear($0.baseAddress!, L, ffn, H, p + "output.dense.wT", p + "output.dense.bias", &tmp) }
            addInPlace(&x, tmp)
            x.withUnsafeMutableBufferPointer { layerNorm($0.baseAddress!, L, p + "output.LayerNorm.weight", p + "output.LayerNorm.bias") }
        }
        return Embedder.normalize(x[0..<H].map(Double.init))
    }
}
