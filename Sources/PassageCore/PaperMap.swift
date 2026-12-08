import Foundation

/// A map of the library: each work is a point, works that talk about the same things sit close and are linked.
/// Built from the local sentence vectors only; nothing is sent anywhere.
enum PaperMap {
    struct Node: Equatable { var id: Int64; var x: Double; var y: Double }
    struct Edge: Equatable { var a: Int64; var b: Int64; var similarity: Double }
    struct Layout: Equatable { var nodes: [Node]; var edges: [Edge] }

    /// Mean of a work's normalised sentence vectors, normalised again. nil for a work without vectors.
    static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for v in vectors where v.count == sum.count { for i in 0..<sum.count { sum[i] += v[i] } }
        let norm = sqrt(sum.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        return sum.map { $0 / norm }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count else { return 0 }
        var d: Float = 0
        for i in 0..<a.count { d += a[i] * b[i] }
        return Double(d)
    }

    /// Each work is linked to its `k` most similar works, when the similarity reaches `minSimilarity`.
    static func edges(centroids: [(id: Int64, vec: [Float])], k: Int = 3, minSimilarity: Double = 0.6) -> [Edge] {
        var seen = Set<String>(), out: [Edge] = []
        for (i, a) in centroids.enumerated() {
            var scored: [(Int, Double)] = []
            for (j, b) in centroids.enumerated() where j != i { scored.append((j, cosine(a.vec, b.vec))) }
            scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : centroids[$0.0].id < centroids[$1.0].id }
            for (j, s) in scored.prefix(k) where s >= minSimilarity {
                let lo = min(a.id, centroids[j].id), hi = max(a.id, centroids[j].id)
                if seen.insert("\(lo)-\(hi)").inserted { out.append(Edge(a: lo, b: hi, similarity: s)) }
            }
        }
        return out.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
    }

    /// A force-directed layout in the unit square. The start is fixed by the ids, so the same library always
    /// gives the same picture.
    static func layout(ids: [Int64], edges: [Edge], iterations: Int = 220) -> Layout {
        let n = ids.count
        guard n > 0 else { return Layout(nodes: [], edges: edges) }
        if n == 1 { return Layout(nodes: [Node(id: ids[0], x: 0.5, y: 0.5)], edges: edges) }
        let sorted = ids.sorted()
        var px = [Double](repeating: 0, count: n), py = [Double](repeating: 0, count: n)
        for (i, _) in sorted.enumerated() {
            let angle = Double(i) / Double(n) * 2 * .pi
            px[i] = 0.5 + 0.35 * cos(angle); py[i] = 0.5 + 0.35 * sin(angle)
        }
        var index: [Int64: Int] = [:]
        for (i, id) in sorted.enumerated() { index[id] = i }
        let ideal = 1.0 / Double(n).squareRoot()
        var temp = 0.1
        for _ in 0..<iterations {
            var dx = [Double](repeating: 0, count: n), dy = [Double](repeating: 0, count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    var rx = px[i] - px[j], ry = py[i] - py[j]
                    var d = (rx * rx + ry * ry).squareRoot()
                    if d < 1e-6 { rx = 1e-3 * Double(i - j); ry = 1e-3; d = (rx * rx + ry * ry).squareRoot() }
                    let f = ideal * ideal / d
                    dx[i] += rx / d * f; dy[i] += ry / d * f
                    dx[j] -= rx / d * f; dy[j] -= ry / d * f
                }
            }
            for e in edges {
                guard let i = index[e.a], let j = index[e.b] else { continue }
                let rx = px[i] - px[j], ry = py[i] - py[j]
                let d = max((rx * rx + ry * ry).squareRoot(), 1e-6)
                let f = d * d / ideal * e.similarity
                dx[i] -= rx / d * f; dy[i] -= ry / d * f
                dx[j] += rx / d * f; dy[j] += ry / d * f
            }
            for i in 0..<n {
                let d = max((dx[i] * dx[i] + dy[i] * dy[i]).squareRoot(), 1e-9)
                let step = min(d, temp)
                px[i] += dx[i] / d * step; py[i] += dy[i] / d * step
            }
            temp *= 0.98
        }
        // fit into 0.05 ... 0.95 so labels have room
        let minX = px.min()!, maxX = px.max()!, minY = py.min()!, maxY = py.max()!
        let w = max(maxX - minX, 1e-9), h = max(maxY - minY, 1e-9)
        let nodes = sorted.enumerated().map { i, id in
            Node(id: id, x: 0.05 + 0.9 * (px[i] - minX) / w, y: 0.05 + 0.9 * (py[i] - minY) / h)
        }
        return Layout(nodes: nodes, edges: edges)
    }

    /// Groups of connected works (one list per group, largest first), to colour the map.
    static func groups(ids: [Int64], edges: [Edge]) -> [[Int64]] {
        var parent: [Int64: Int64] = [:]
        for id in ids { parent[id] = id }
        func find(_ x: Int64) -> Int64 { var r = x; while parent[r]! != r { r = parent[r]! }; return r }
        for e in edges where parent[e.a] != nil && parent[e.b] != nil {
            let ra = find(e.a), rb = find(e.b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        var by: [Int64: [Int64]] = [:]
        for id in ids { by[find(id), default: []].append(id) }
        return by.values.map { $0.sorted() }.sorted { $0.count != $1.count ? $0.count > $1.count : $0[0] < $1[0] }
    }
}
