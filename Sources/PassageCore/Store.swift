import Foundation
import SQLite3

/// One source document: a PDF from a folder or a Zotero attachment, or a Markdown note.
struct DocMeta {
    var source: String          // "folder", "zotero", "notes"
    var path: String
    var key: String?            // Zotero attachment key
    var title: String
    var authors: [String]       // last names, in order
    var year: String?
    var citekey: String
    var mtime: Double
}

/// A passage: a few sentences of PDF text, one highlight, one comment or one note paragraph.
struct Chunk {
    var kind: String            // "text", "highlight", "comment", "md"
    var pageLabel: String?
    var pageIndex: Int?
    var text: String
    var comment: String?
    var sentences: [String]     // units that get embedded
}

final class Store {
    let db: DB

    init(path: String) throws {
        db = try DB(path: path)
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;")
        try db.exec("""
        CREATE TABLE IF NOT EXISTS docs(
          id INTEGER PRIMARY KEY, source TEXT, path TEXT UNIQUE, zkey TEXT,
          title TEXT, authors TEXT, year TEXT, citekey TEXT, mtime REAL);
        CREATE TABLE IF NOT EXISTS chunks(
          id INTEGER PRIMARY KEY, doc_id INTEGER REFERENCES docs(id) ON DELETE CASCADE,
          kind TEXT, page_label TEXT, page_index INTEGER, text TEXT, comment TEXT);
        CREATE TABLE IF NOT EXISTS vecs(
          chunk_id INTEGER REFERENCES chunks(id) ON DELETE CASCADE, vec BLOB);
        CREATE INDEX IF NOT EXISTS vecs_chunk ON vecs(chunk_id);
        CREATE INDEX IF NOT EXISTS chunks_doc ON chunks(doc_id);
        CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(text, tokenize='porter unicode61');
        CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT);
        """)
    }

    func meta(_ k: String) -> String? {
        guard let s = try? db.prepare("SELECT v FROM meta WHERE k=?") else { return nil }
        s.bind(1, k)
        return s.step() ? s.string(0) : nil
    }

    func setMeta(_ k: String, _ v: String) throws {
        let s = try db.prepare("INSERT INTO meta(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v")
        s.bind(1, k); s.bind(2, v)
        try s.run()
    }

    func docMtime(path: String) -> Double? {
        guard let s = try? db.prepare("SELECT mtime FROM docs WHERE path=?") else { return nil }
        s.bind(1, path)
        return s.step() ? s.double(0) : nil
    }

    /// The first passage of a document, for showing what it is about.
    func firstText(docID: Int64) -> String? {
        guard let s = try? db.prepare("SELECT text FROM chunks WHERE doc_id=? AND kind IN ('text','md') ORDER BY page_index, id LIMIT 1") else { return nil }
        s.bind(1, docID)
        return s.step() ? s.string(0) : nil
    }

    /// The file was moved: keep its passages, highlights and vectors under the new path.
    func relocate(from old: String, to new: String) throws {
        let s = try db.prepare("UPDATE docs SET path=? WHERE path=?")
        s.bind(1, new); s.bind(2, old)
        try s.run()
    }

    /// A whole folder is now at another path (on iPadOS the app's container moves when the app is reinstalled or
    /// updated, and a folder from the document picker can resolve to a new path): documents under `old` keep their
    /// passages, highlights and vectors under `new`, so nothing is read again. Returns how many documents moved.
    @discardableResult
    func relocateFolder(from old: String, to new: String) throws -> Int {
        let o = old.hasSuffix("/") ? old : old + "/", n = new.hasSuffix("/") ? new : new + "/"
        guard o != n else { return 0 }
        // substr instead of LIKE, so a % or _ in a folder name is not read as a pattern
        let s = try db.prepare("UPDATE docs SET path = ? || substr(path, length(?) + 1) WHERE substr(path, 1, length(?)) = ?")
        s.bind(1, n); s.bind(2, o); s.bind(3, o); s.bind(4, o)
        try s.run()
        return Int(sqlite3_changes(db.handle))
    }

    func deleteDoc(path: String) throws {
        let ids = try db.prepare("SELECT c.id FROM chunks c JOIN docs d ON d.id=c.doc_id WHERE d.path=?")
        ids.bind(1, path)
        let delFts = try db.prepare("DELETE FROM chunks_fts WHERE rowid=?")
        var chunkIDs: [Int64] = []
        while ids.step() { chunkIDs.append(ids.int(0)) }
        for id in chunkIDs { delFts.bind(1, id); try delFts.run() }
        let d = try db.prepare("DELETE FROM docs WHERE path=?")
        d.bind(1, path)
        try d.run()
    }

    /// Removes documents of a source that are no longer present.
    func prune(source: String, keep: Set<String>) throws -> Int {
        let s = try db.prepare("SELECT path FROM docs WHERE source=?")
        s.bind(1, source)
        var gone: [String] = []
        while s.step() { if let p = s.string(0), !keep.contains(p) { gone.append(p) } }
        for p in gone { try deleteDoc(path: p) }
        return gone.count
    }

    /// Writes a document with its chunks and their sentence vectors (already L2-normalised).
    func write(doc: DocMeta, chunks: [Chunk], vectors: [[[Float]]]) throws {
        try db.exec("BEGIN")
        do {
            try deleteDoc(path: doc.path)
            let d = try db.prepare("INSERT INTO docs(source,path,zkey,title,authors,year,citekey,mtime) VALUES(?,?,?,?,?,?,?,?)")
            d.bind(1, doc.source); d.bind(2, doc.path); d.bind(3, doc.key); d.bind(4, doc.title)
            d.bind(5, doc.authors.joined(separator: "; ")); d.bind(6, doc.year); d.bind(7, doc.citekey); d.bind(8, doc.mtime)
            try d.run()
            let docID = db.lastInsertID
            let c = try db.prepare("INSERT INTO chunks(doc_id,kind,page_label,page_index,text,comment) VALUES(?,?,?,?,?,?)")
            let f = try db.prepare("INSERT INTO chunks_fts(rowid,text) VALUES(?,?)")
            let v = try db.prepare("INSERT INTO vecs(chunk_id,vec) VALUES(?,?)")
            for (i, ch) in chunks.enumerated() {
                c.bind(1, docID); c.bind(2, ch.kind); c.bind(3, ch.pageLabel)
                if let pi = ch.pageIndex { c.bind(4, Int64(pi)) } else { c.bind(4, nil as String?) }
                c.bind(5, ch.text); c.bind(6, ch.comment)
                try c.run()
                let chunkID = db.lastInsertID
                f.bind(1, chunkID); f.bind(2, ch.text + (ch.comment.map { " " + $0 } ?? ""))
                try f.run()
                for vec in vectors[i] {
                    v.bind(1, chunkID)
                    v.bind(2, vec.withUnsafeBufferPointer { Data(buffer: $0) })
                    try v.run()
                }
            }
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
    }

    func counts() throws -> (docs: Int64, chunks: Int64, vecs: Int64) {
        func one(_ sql: String) throws -> Int64 { let s = try db.prepare(sql); s.step(); return s.int(0) }
        return (try one("SELECT count(*) FROM docs"), try one("SELECT count(*) FROM chunks"), try one("SELECT count(*) FROM vecs"))
    }
}

/// A document as the library list shows it.
struct DocRow: Identifiable, Hashable {
    var id: Int64
    var source: String
    var path: String
    var title: String
    var authors: [String]
    var year: String?
    var citekey: String
    var passages: Int
    var annotations: Int
    var isNote: Bool { source == "notes" }
    var byline: String {
        let who: String
        switch authors.count {
        case 0: who = ""
        case 1: who = authors[0]
        case 2: who = "\(authors[0]) & \(authors[1])"
        default: who = "\(authors[0]) et al."
        }
        return [who, year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension Store {
    static let hitColumns = "c.id, c.kind, c.text, c.comment, c.page_label, c.page_index, d.title, d.authors, d.year, d.citekey, d.path"

    static func hit(from s: Stmt) -> Hit {
        Hit(chunkID: s.int(0), score: 0, kind: s.string(1) ?? "", text: s.string(2) ?? "", comment: s.string(3),
            pageLabel: s.string(4), pageIndex: s.isNull(5) ? nil : Int(s.int(5)), title: s.string(6) ?? "",
            authors: (s.string(7) ?? "").components(separatedBy: "; ").filter { !$0.isEmpty },
            year: s.string(8), citekey: s.string(9) ?? "", path: s.string(10) ?? "")
    }

    func listDocs() throws -> [DocRow] {
        let s = try db.prepare("""
            SELECT d.id, d.source, d.path, d.title, d.authors, d.year, d.citekey, count(c.id),
                   coalesce(sum(c.kind IN ('highlight','comment')), 0)
            FROM docs d LEFT JOIN chunks c ON c.doc_id = d.id GROUP BY d.id ORDER BY lower(d.title)
            """)
        var out: [DocRow] = []
        while s.step() {
            out.append(DocRow(id: s.int(0), source: s.string(1) ?? "", path: s.string(2) ?? "", title: s.string(3) ?? "",
                              authors: (s.string(4) ?? "").components(separatedBy: "; ").filter { !$0.isEmpty },
                              year: s.string(5), citekey: s.string(6) ?? "", passages: Int(s.int(7)), annotations: Int(s.int(8))))
        }
        return out
    }

    /// Zotero attachment keys by document, for zotero://open-pdf links in literature notes.
    func zoteroKeys() throws -> [Int64: String] {
        let s = try db.prepare("SELECT id, zkey FROM docs WHERE zkey IS NOT NULL AND zkey != ''")
        var out: [Int64: String] = [:]
        while s.step() { out[s.int(0)] = s.string(1) }
        return out
    }

    /// Highlights and comments from Zotero or the PDFs themselves, grouped by document.
    func annotations() throws -> [Hit] {
        let s = try db.prepare("SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id " +
                               "WHERE c.kind IN ('highlight','comment') ORDER BY lower(d.title), c.page_index, c.id")
        var out: [Hit] = []
        while s.step() { out.append(Store.hit(from: s)) }
        return out
    }

    /// The passages of one document in order (used to show a note's text).
    func passages(docID: Int64) throws -> [Hit] {
        let s = try db.prepare("SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id WHERE d.id = ? ORDER BY c.id")
        s.bind(1, docID)
        var out: [Hit] = []
        while s.step() { out.append(Store.hit(from: s)) }
        return out
    }

    /// One normalised vector per work (the mean of its sentence vectors), for the map of the library (0.9.0).
    /// Notes are left out; works with fewer than `minVectors` sentences are too thin to place.
    func centroids(dim: Int, minVectors: Int = 5) throws -> [(id: Int64, vec: [Float])] {
        let s = try db.prepare("SELECT c.doc_id, v.vec FROM vecs v JOIN chunks c ON c.id = v.chunk_id JOIN docs d ON d.id = c.doc_id WHERE d.source != 'notes' ORDER BY c.doc_id")
        var out: [(id: Int64, vec: [Float])] = []
        var current: Int64 = -1, sum = [Float](repeating: 0, count: dim), count = 0
        func flush() {
            guard current >= 0, count >= minVectors, let c = PaperMap.centroid([sum]) else { return }
            out.append((current, c))
        }
        while s.step() {
            let doc = s.int(0)
            if doc != current { flush(); current = doc; sum = [Float](repeating: 0, count: dim); count = 0 }
            let d = s.data(1)
            guard d.count == dim * 4 else { continue }
            d.withUnsafeBytes { raw in
                let f = raw.bindMemory(to: Float.self)
                for i in 0..<dim { sum[i] += f[i] }
            }
            count += 1
        }
        flush()
        return out
    }
}

/// What surrounds a passage in its paper (0.7.0): the passage before and after, and the highlights on the same page.
struct PassageContext {
    var before: Hit?
    var after: Hit?
    var marks: [Hit]
    var isEmpty: Bool { before == nil && after == nil && marks.isEmpty }
}

extension Store {
    func context(of chunkID: Int64) -> PassageContext {
        func one(_ sql: String) -> Hit? {
            guard let s = try? db.prepare(sql) else { return nil }
            s.bind(1, chunkID); s.bind(2, chunkID)
            return s.step() ? Store.hit(from: s) : nil
        }
        let base = "SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id WHERE c.kind IN ('text','md') AND c.doc_id = (SELECT doc_id FROM chunks WHERE id = ?) AND c.id"
        let before = one(base + " < ? ORDER BY c.id DESC LIMIT 1")
        let after = one(base + " > ? ORDER BY c.id ASC LIMIT 1")
        var marks: [Hit] = []
        if let s = try? db.prepare("""
            SELECT \(Store.hitColumns) FROM chunks c JOIN docs d ON d.id = c.doc_id
            WHERE c.kind IN ('highlight','comment') AND c.id != ?
              AND c.doc_id = (SELECT doc_id FROM chunks WHERE id = ?)
              AND c.page_index IS NOT NULL AND c.page_index = (SELECT page_index FROM chunks WHERE id = ?)
            ORDER BY c.id LIMIT 6
            """) {
            s.bind(1, chunkID); s.bind(2, chunkID); s.bind(3, chunkID)
            while s.step() { marks.append(Store.hit(from: s)) }
        }
        return PassageContext(before: before, after: after, marks: marks)
    }
}
