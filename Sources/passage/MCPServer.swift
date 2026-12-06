import Foundation

/// Passage as a local MCP server (Model Context Protocol, stdio transport). Claude Desktop, the ChatGPT desktop app
/// and Codex start `Passage mcp` themselves and call its tools; the answer is written by the user's own Claude or
/// ChatGPT plan, while the library never leaves this Mac except for the passages a tool returns.
///
/// Messages are JSON-RPC 2.0, one per line on stdin and stdout. Logs go to stderr only.
final class MCPServer {
    static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let indexPath: String
    let modelDir: String?
    private var searcher: Searcher?
    private var store: Store?
    private var refs: [String: RefMeta]?

    init(indexPath: String, modelDir: String?) {
        self.indexPath = indexPath
        self.modelDir = modelDir
    }

    static func log(_ s: String) { FileHandle.standardError.write(Data(("passage-mcp: " + s + "\n").utf8)) }

    // MARK: loop

    func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]); continue
            }
            let id = msg["id"]
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            guard id != nil else { continue }   // notifications (initialized, cancelled) need no answer
            do {
                send(["jsonrpc": "2.0", "id": id!, "result": try handle(method, params)])
            } catch let e as RPCError {
                send(["jsonrpc": "2.0", "id": id!, "error": ["code": e.code, "message": e.message]])
            } catch {
                send(["jsonrpc": "2.0", "id": id!, "error": ["code": -32603, "message": "\(error)"]])
            }
        }
        exit(0)
    }

    struct RPCError: Error { var code: Int; var message: String }

    private func send(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        // the client has gone away: stop instead of failing on every later write
        do { try FileHandle.standardOutput.write(contentsOf: d + Data("\n".utf8)) } catch { exit(0) }
    }

    func handle(_ method: String, _ params: [String: Any]) throws -> Any {
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return [
                "protocolVersion": Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "passage", "title": "Passage: Find and Cite", "version": appVersion],
                "instructions": """
                Passage searches the user's own research library (PDFs, scans, highlights, notes) on this Mac by meaning \
                and returns exact passages with page numbers and APA 7 citations. Use search_library first; quote only \
                text returned by the tools, and cite with the citation it gives. Never invent quotes or page numbers.
                """,
            ]
        case "ping":
            return [String: Any]()
        case "tools/list":
            return ["tools": Self.tools]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let (text, structured) = try call(name, args)
                var r: [String: Any] = ["content": [["type": "text", "text": text]]]
                if let structured { r["structuredContent"] = structured }
                return r
            } catch let e as RPCError where e.code == -32602 {
                throw e
            } catch {
                // tool errors are results the model can read, not protocol errors
                return ["content": [["type": "text", "text": "Error: \(error)"]], "isError": true]
            }
        default:
            throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: tools

    static let tools: [[String: Any]] = [
        [
            "name": "search_library",
            "title": "Search my library",
            "description": "Search the user's own papers, highlights and notes by meaning (not only exact words). Returns passages with an id, the work, page and an APA 7 citation. Use for any question about what the user's reading says.",
            "inputSchema": ["type": "object", "properties": [
                "query": ["type": "string", "description": "What to look for, in plain words"],
                "limit": ["type": "integer", "description": "How many passages, 1 to 20 (default 8)"],
            ], "required": ["query"]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "get_passage",
            "title": "Read a passage in context",
            "description": "Return one passage by id with the passages around it in the same work, to read the context before quoting.",
            "inputSchema": ["type": "object", "properties": [
                "id": ["type": "integer", "description": "Passage id from search_library"],
                "context": ["type": "integer", "description": "Passages before and after, 0 to 5 (default 1)"],
            ], "required": ["id"]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "cite_passage",
            "title": "Cite a passage",
            "description": "Return a citation for a passage: 'apa' (Smith et al., 2021, p. 4), 'apa-narrative' Smith et al. (2021, p. 4), 'quote' the passage quoted with its APA citation, 'pandoc' [@key, p. 4].",
            "inputSchema": ["type": "object", "properties": [
                "id": ["type": "integer"],
                "style": ["type": "string", "enum": ["apa", "apa-narrative", "quote", "pandoc"]],
            ], "required": ["id"]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "reference_list",
            "title": "APA reference list",
            "description": "APA 7 reference list entries for citation keys (from search results or a draft), alphabetical, with what is missing for a complete entry.",
            "inputSchema": ["type": "object", "properties": [
                "citekeys": ["type": "array", "items": ["type": "string"]],
            ], "required": ["citekeys"]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "list_documents",
            "title": "List my documents",
            "description": "The works in the user's library: title, authors, year, citation key, number of passages. Optional filter on title or author.",
            "inputSchema": ["type": "object", "properties": [
                "filter": ["type": "string"],
            ]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "list_highlights",
            "title": "List my highlights",
            "description": "The user's highlights and comments from PDFs and Zotero, with work, page and the user's own comment. Optional filter.",
            "inputSchema": ["type": "object", "properties": [
                "filter": ["type": "string"],
            ]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
    ]

    private func openStore() throws -> Store {
        if let store { return store }
        guard FileManager.default.fileExists(atPath: indexPath) else {
            throw RPCError(code: -32000, message: "No Passage index yet. Open Passage and add a library first.")
        }
        let s = try Store(path: indexPath); store = s; return s
    }

    private func openSearcher() throws -> Searcher {
        if let searcher { return searcher }
        let s = try openStore()
        guard let modelDir else { throw RPCError(code: -32000, message: "The search model is missing.") }
        let e = try Embedder(model: modelDir)
        // the app stores "bge:model", the command line the model folder; both are the same bge-small weights
        func family(_ n: String) -> String { n.lowercased().contains("bge") ? "bge" : n }
        if let m = s.meta("model"), family(m) != family(e.name) { throw RPCError(code: -32000, message: "The index was built by another model. Open Passage once to rebuild it.") }
        let r = Searcher(store: s, embedder: e); searcher = r; return r
    }

    private func references() -> [String: RefMeta] {
        if let refs { return refs }
        // the app's own settings, also when started as a plain command line tool
        let d = Bundle.main.bundleIdentifier != nil ? UserDefaults.standard : (UserDefaults(suiteName: "cloud.framewright.passage") ?? .standard)
        let docs = (try? openStore().listDocs()) ?? []
        let bibs = (d.string(forKey: "bibFile").map { [URL(fileURLWithPath: $0)] } ?? [])
            + References.bibFiles(in: d.string(forKey: "pdfFolder").map { URL(fileURLWithPath: $0) })
        let loaded = References.load(zotero: d.string(forKey: "zoteroDir").map { URL(fileURLWithPath: $0) }, bibFiles: bibs, docs: docs)
        // details the student looked up at Crossref and confirmed, kept next to the index
        let r = Crossref.apply(loaded, supportDir: URL(fileURLWithPath: indexPath).deletingLastPathComponent())
        refs = r; return r
    }

    private func isNote(_ h: Hit) -> Bool { h.citekey.hasPrefix("note:") }
    private func apa(_ h: Hit, narrative: Bool = false) -> String {
        isNote(h) ? "the user's own note" : Citation.format(narrative ? "apa-narrative" : "apa", citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel, title: h.title)
    }
    private func describe(_ h: Hit) -> [String: Any] {
        var o: [String: Any] = ["id": h.chunkID, "work": h.title, "kind": h.kind == "md" ? "note" : h.kind, "text": h.text,
                                "citation": apa(h), "citekey": isNote(h) ? "" : h.citekey]
        if let p = h.pageLabel { o["page"] = p }
        if let c = h.comment { o["user_comment"] = c }
        return o
    }
    private func render(_ h: Hit, n: Int? = nil) -> String {
        var head = (n.map { "[\($0)] " } ?? "") + "id \(h.chunkID) · \(h.title)"
        if let p = h.pageLabel { head += " · page \(p)" }
        head += " · \(apa(h))"
        if h.kind == "highlight" { head += " · user highlight" }
        var s = head + "\n" + h.text
        if let c = h.comment { s += "\nUser comment: \(c)" }
        return s
    }

    private func passage(_ id: Int64) throws -> (Hit, Int64) {
        let st = try openStore()
        let q = try st.db.prepare("SELECT \(Store.hitColumns), c.doc_id FROM chunks c JOIN docs d ON d.id = c.doc_id WHERE c.id = ?")
        q.bind(1, id)
        guard q.step() else { throw RPCError(code: -32602, message: "No passage with id \(id)") }
        return (Store.hit(from: q), q.int(11))
    }

    func call(_ name: String, _ a: [String: Any]) throws -> (String, [String: Any]?) {
        // a number far outside Int (1e300) or not finite must be refused, not crash the server
        func int(_ k: String) -> Int? {
            if let n = a[k] as? Int { return n }
            if let d = a[k] as? Double { return d.isFinite && abs(d) < 1e15 ? Int(d) : nil }
            return (a[k] as? String).flatMap(Int.init)
        }
        switch name {
        case "search_library":
            guard let q = a["query"] as? String, q.trimmingCharacters(in: .whitespaces).count >= 3 else {
                throw RPCError(code: -32602, message: "query must have at least 3 characters")
            }
            let limit = max(1, min(int("limit") ?? 8, 20))
            let hits = try openSearcher().search(q, mode: "hybrid", limit: limit)
            if hits.isEmpty { return ("Nothing in the library matches this. Try other words.", ["passages": []]) }
            let text = hits.enumerated().map { render($1, n: $0 + 1) }.joined(separator: "\n\n")
            return ("\(hits.count) passages from the user's library (best first). Quote only this text and use the citations given.\n\n" + text,
                    ["passages": hits.map(describe)])

        case "get_passage":
            guard let id = int("id") else { throw RPCError(code: -32602, message: "id is required") }
            let ctx = max(0, min(int("context") ?? 1, 5))
            let (h, docID) = try passage(Int64(id))
            var all = try openStore().passages(docID: docID).filter { $0.kind == h.kind }
            if all.isEmpty { all = [h] }
            let i = all.firstIndex { $0.chunkID == h.chunkID } ?? 0
            let around = Array(all[max(0, i - ctx)...min(all.count - 1, i + ctx)])
            let text = around.map { ($0.chunkID == h.chunkID ? ">> " : "") + render($0) }.joined(separator: "\n\n")
            return (text, ["passage": describe(h), "context": around.map(describe)])

        case "cite_passage":
            guard let id = int("id") else { throw RPCError(code: -32602, message: "id is required") }
            let (h, _) = try passage(Int64(id))
            let style = a["style"] as? String ?? "apa"
            let out: String
            switch style {
            case "apa-narrative": out = apa(h, narrative: true)
            case "quote": out = isNote(h) ? h.text : Citation.quote(h.text, citation: apa(h), format: "apa")
            case "pandoc": out = isNote(h) ? "" : Citation.format("pandoc", citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel)
            default: out = apa(h)
            }
            return (out, ["citation": out])

        case "reference_list":
            let keys = Array(((a["citekeys"] as? [String]) ?? []).prefix(500))
            let refs = references()
            var lines: [String] = [], missing: [String] = []
            let known = keys.compactMap { refs[$0] }.sorted { ($0.authors.first?.family ?? $0.title).lowercased() < ($1.authors.first?.family ?? $1.title).lowercased() }
            for r in known {
                lines.append(References.entry(r).map { $0.1 ? "*\($0.0)*" : $0.0 }.joined())
                let g = References.gaps(r)
                if !g.isEmpty { missing.append("\(r.key): missing \(g.joined(separator: ", "))") }
            }
            let unknown = keys.filter { refs[$0] == nil }
            var text = lines.joined(separator: "\n\n")
            if !missing.isEmpty { text += "\n\nIncomplete entries:\n" + missing.joined(separator: "\n") }
            if !unknown.isEmpty { text += "\n\nNot in the library: " + unknown.joined(separator: ", ") }
            return (text.isEmpty ? "No references." : text, ["entries": lines, "incomplete": missing, "unknown": unknown])

        case "list_documents":
            let f = (a["filter"] as? String)?.lowercased() ?? ""
            let docs = try openStore().listDocs().filter { f.isEmpty || $0.title.lowercased().contains(f) || $0.authors.joined(separator: " ").lowercased().contains(f) }
            let text = docs.map { d in
                d.isNote ? "note · \(d.title) · \(d.passages) passages"
                         : "\(d.citekey) · \(d.byline) (\(d.year ?? "n.d.")) · \(d.title) · \(d.passages) passages, \(d.annotations) highlights"
            }.joined(separator: "\n")
            return ("\(docs.count) documents\n" + text, ["documents": docs.map { ["title": $0.title, "authors": $0.authors, "year": $0.year ?? "",
                                                                                  "citekey": $0.isNote ? "" : $0.citekey, "note": $0.isNote] }])

        case "list_highlights":
            let f = (a["filter"] as? String)?.lowercased() ?? ""
            let anns = try openStore().annotations().filter {
                f.isEmpty || $0.text.lowercased().contains(f) || $0.title.lowercased().contains(f) || ($0.comment ?? "").lowercased().contains(f)
            }
            return (anns.isEmpty ? "No highlights." : anns.map { render($0) }.joined(separator: "\n\n"), ["highlights": anns.map(describe)])

        default:
            throw RPCError(code: -32602, message: "Unknown tool: \(name)")
        }
    }
}
