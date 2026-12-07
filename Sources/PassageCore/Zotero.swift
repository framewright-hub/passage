import Foundation

/// Reads a Zotero data directory without changing it. The database is copied first,
/// because Zotero keeps it locked while running.
struct ZoteroAttachment {
    var meta: DocMeta
    var pdfURL: URL
    var annotations: [Chunk]
}

enum Zotero {
    static func read(dataDir: URL) throws -> [ZoteroAttachment] {
        let src = dataDir.appendingPathComponent("zotero.sqlite")
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw SQLiteError(description: "no zotero.sqlite in \(dataDir.path)")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("passage-zotero-\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: src, to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let db = try DB(path: tmp.path, readOnly: true)

        let bbtKeys = betterBibTeXKeys(dataDir: dataDir)
        let deleted: Set<Int64> = {
            guard db.tableExists("deletedItems"), let s = try? db.prepare("SELECT itemID FROM deletedItems") else { return [] }
            var out = Set<Int64>(); while s.step() { out.insert(s.int(0)) }; return out
        }()

        let att = try db.prepare("""
            SELECT ia.itemID, ia.parentItemID, ia.linkMode, ia.path, i.key
            FROM itemAttachments ia JOIN items i ON i.itemID = ia.itemID
            WHERE ia.contentType = 'application/pdf'
            """)
        let fieldsQ = try db.prepare("""
            SELECT f.fieldName, v.value FROM itemData d
            JOIN fields f ON f.fieldID = d.fieldID JOIN itemDataValues v ON v.valueID = d.valueID
            WHERE d.itemID = ?
            """)
        let creatorsQ = try db.prepare("""
            SELECT c.lastName, c.firstName FROM itemCreators ic JOIN creators c ON c.creatorID = ic.creatorID
            WHERE ic.itemID = ? ORDER BY ic.orderIndex
            """)
        let annQ: Stmt? = db.tableExists("itemAnnotations")
            ? try db.prepare("SELECT itemID, type, text, comment, pageLabel, position FROM itemAnnotations WHERE parentItemID = ? ORDER BY sortIndex")
            : nil

        var out: [ZoteroAttachment] = []
        while att.step() {
            let attID = att.int(0)
            if deleted.contains(attID) { continue }
            let parentID: Int64? = att.isNull(1) ? nil : att.int(1)
            if let p = parentID, deleted.contains(p) { continue }
            let linkMode = att.int(2)
            let rawPath = att.string(3) ?? ""
            let key = att.string(4) ?? ""

            let url: URL
            if rawPath.hasPrefix("storage:") {
                let name = String(rawPath.dropFirst("storage:".count))
                // a shared or damaged library must not point Passage at files outside Zotero's storage folder
                guard isPlainName(name), isPlainName(key) else { continue }
                url = dataDir.appendingPathComponent("storage").appendingPathComponent(key).appendingPathComponent(name)
            } else if linkMode == 2, rawPath.hasPrefix("/") {
                url = URL(fileURLWithPath: rawPath)
            } else { continue }   // relative linked files and URLs are not supported yet
            guard FileManager.default.fileExists(atPath: url.path) else { continue }

            // metadata comes from the parent item when there is one
            let metaID = parentID ?? attID
            var fields: [String: String] = [:]
            fieldsQ.bind(1, metaID)
            while fieldsQ.step() { if let n = fieldsQ.string(0), let v = fieldsQ.string(1) { fields[n] = v } }
            fieldsQ.reset()
            var authors: [String] = []
            creatorsQ.bind(1, metaID)
            while creatorsQ.step() { if let l = creatorsQ.string(0), !l.isEmpty { authors.append(l) } }
            creatorsQ.reset()

            let year = fields["date"].flatMap { d in d.range(of: #"\d{4}"#, options: .regularExpression).map { String(d[$0]) } }
            let title = fields["title"] ?? url.deletingPathExtension().lastPathComponent
            let citekey = bbtKeys[metaID]
                ?? fields["citationKey"]
                ?? extraCitationKey(fields["extra"])
                ?? Citation.makeKey(authors: authors, year: year, title: title)

            var anns: [Chunk] = []
            if let annQ {
                annQ.bind(1, attID)
                while annQ.step() {
                    let type = annQ.int(1)          // 1 highlight, 2 note, 3 image, 4 ink, 5 underline, 6 text
                    let text = Extract.clean(annQ.string(2) ?? "")
                    let comment = Extract.clean(annQ.string(3) ?? "")
                    let label = annQ.string(4)
                    let pageIndex = annQ.string(5).flatMap(pageIndexFromPosition)
                    if (type == 1 || type == 5), Extract.wordCount(text) >= 2 {
                        var units = [text]; if !comment.isEmpty { units.append(comment) }
                        anns.append(Chunk(kind: "highlight", pageLabel: label, pageIndex: pageIndex, text: text,
                                          comment: comment.isEmpty ? nil : comment, sentences: units))
                    } else if Extract.wordCount(comment) >= 2 {
                        anns.append(Chunk(kind: "comment", pageLabel: label, pageIndex: pageIndex, text: comment,
                                          comment: nil, sentences: Extract.sentences(comment)))
                    }
                }
                annQ.reset()
            }

            let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?
                .map { $0.timeIntervalSince1970 } ?? 0
            // annotation changes do not touch the PDF, so a hash of them is folded into the change marker
            var h: UInt64 = 1469598103934665603
            for b in anns.map({ $0.text + "|" + ($0.comment ?? "") + "|" + ($0.pageLabel ?? "") }).joined(separator: "\n").utf8 {
                h = (h ^ UInt64(b)) &* 1099511628211
            }
            let meta = DocMeta(source: "zotero", path: url.path, key: key, title: title, authors: authors,
                               year: year, citekey: citekey, mtime: mtime + Double(h % 1_000_000) / 1e7)
            out.append(ZoteroAttachment(meta: meta, pdfURL: url, annotations: anns))
        }
        return out
    }

    /// A single file or folder name: not empty, no path separator, not "." or "..".
    static func isPlainName(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.contains("\0")
    }

    static func extraCitationKey(_ extra: String?) -> String? {
        guard let extra else { return nil }
        for line in extra.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "citation key" {
                let k = parts[1].trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { return k }
            }
        }
        return nil
    }

    static func pageIndexFromPosition(_ json: String) -> Int? {
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["pageIndex"] as? Int
    }

    /// Better BibTeX keeps citation keys in its own database next to zotero.sqlite.
    static func betterBibTeXKeys(dataDir: URL) -> [Int64: String] {
        let p = dataDir.appendingPathComponent("better-bibtex.sqlite")
        guard FileManager.default.fileExists(atPath: p.path) else { return [:] }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("passage-bbt-\(UUID().uuidString).sqlite")
        guard (try? FileManager.default.copyItem(at: p, to: tmp)) != nil else { return [:] }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let db = try? DB(path: tmp.path, readOnly: true), db.tableExists("citationkey"),
              let s = try? db.prepare("SELECT itemID, citationKey FROM citationkey") else { return [:] }
        var out: [Int64: String] = [:]
        while s.step() { if let k = s.string(1) { out[s.int(0)] = k } }
        return out
    }
}
