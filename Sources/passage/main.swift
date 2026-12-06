import Foundation
import AppKit

let usage = """
passage: find a half-remembered passage in your papers and cite it (local, no cloud)

  passage index [--pdfs DIR] [--zotero DIR] [--notes DIR]
  passage search "QUERY" [--mode hybrid|vector|keyword] [-k 5] [--format apa|apa-narrative|pandoc|latex] [--copy] [--json]
  passage eval QUERIES.json [-k 5]
  passage stats
  passage latex draft.md OUT_DIR|OUT.zip [--bib file.bib]   main.tex and references.bib for Overleaf
  passage bibtex OUT.bib [--bib file.bib]                   every reference as one .bib file
  passage embed "TEXT" [--query]      prints the vector (for checking the model)

  --db PATH   index file (default ./passage.sqlite, or $PASSAGE_DB)
  --model DIR|apple  embedding model: a folder with weights.bin, weights.json, tokenizer.json
              (default ./models/bge-small-en-v1.5, or $PASSAGE_MODEL); the index remembers it
  --pdfs DIR  folder of PDFs; optional DIR/library.json gives title, authors, year, citekey per file
  --zotero DIR  Zotero data directory (contains zotero.sqlite and storage/); read only
"""

// A program Passage writes to (Claude Code, Codex, an MCP client) may quit first. Without this the write
// would end Passage with SIGPIPE; with it the write fails and is handled where it happens.
signal(SIGPIPE, SIG_IGN)

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i); return true
}
func fail(_ msg: String) -> Never { FileHandle.standardError.write((msg + "\n").data(using: .utf8)!); exit(1) }
func expand(_ p: String) -> URL { URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL }

// launched as Passage.app (or with "app"): run the menu bar app instead of the command line
if (args.isEmpty && Bundle.main.bundleURL.pathExtension == "app") || args.first == "app" {
    PassageApp.run()
}

guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()
let bibOpt = option("--bib")
let zoteroRefOpt = option("--refs-zotero")
let dbPath = option("--db") ?? ProcessInfo.processInfo.environment["PASSAGE_DB"] ?? "passage.sqlite"
let requestedModel = option("--model") ?? ProcessInfo.processInfo.environment["PASSAGE_MODEL"]
let defaultModel = FileManager.default.fileExists(atPath: "models/bge-small-en-v1.5/weights.bin")
    ? expand("models/bge-small-en-v1.5").path : "apple"

/// The index stores which model made its vectors; searching with another model would compare apples and pears.
func embedder(for store: Store, indexing: Bool) throws -> Embedder {
    let stored = store.meta("model") ?? (((try? store.counts().docs) ?? 0) > 0 ? "apple" : nil)
    let wanted = requestedModel.map { $0 == "apple" ? "apple" : expand($0).path } ?? stored ?? defaultModel
    if let stored, stored != wanted, (try store.counts().docs) > 0 {
        fail("this index was built with \(stored); use that --model or a new --db")
    }
    let e = try Embedder(model: wanted)
    if indexing { try store.setMeta("model", wanted) }
    return e
}

do {
    switch command {
    case "index":
        let store = try Store(path: dbPath)
        let embedder = try embedder(for: store, indexing: true)
        print("Model: \(embedder.name)")
        let pdfs = option("--pdfs").map(expand)
        let zotero = option("--zotero").map(expand)
        let notes = option("--notes").map(expand)
        if pdfs == nil && zotero == nil && notes == nil { fail("index needs --pdfs, --zotero or --notes") }
        let stats = try Indexer.run(store: store, embedder: embedder, pdfs: pdfs, zotero: zotero, notes: notes,
                                    log: { print($0) })
        print("Done: " + stats.summary)

    case "search":
        let mode = option("--mode") ?? "hybrid"
        let k = Int(option("-k") ?? "5") ?? 5
        let fmt = option("--format") ?? "pandoc"
        let copy = flag("--copy"), json = flag("--json")
        guard let query = args.first else { fail("search needs a query") }
        let store = try Store(path: dbPath)
        let searcher = Searcher(store: store, embedder: try embedder(for: store, indexing: false))
        let hits = try searcher.search(query, mode: mode, limit: k)
        let cites = hits.map { $0.citekey.hasPrefix("note:") ? "[your note]"
            : Citation.format(fmt, citekey: $0.citekey, authors: $0.authors, year: $0.year, page: $0.pageLabel, title: $0.title) }
        if json {
            let arr: [[String: Any]] = zip(hits, cites).map { h, c in
                ["text": h.text, "comment": h.comment as Any, "page": h.pageLabel as Any, "kind": h.kind,
                 "title": h.title, "citekey": h.citekey, "citation": c, "path": h.path, "score": h.score]
            }
            print(String(data: try JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted]), encoding: .utf8)!)
        } else if hits.isEmpty {
            print("No passages found.")
        } else {
            for (i, (h, c)) in zip(hits, cites).enumerated() {
                let tag = h.kind == "text" ? "" : " [\(h.kind)]"
                print("\(i + 1). \(h.title)\(tag)  \(c)")
                print("   \"\(h.text.count > 400 ? String(h.text.prefix(400)) + "…" : h.text)\"")
                if let cm = h.comment { print("   note: \(cm)") }
                print("")
            }
        }
        if copy, let h = hits.first {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Citation.quote(h.text, citation: cites[0], format: fmt), forType: .string)
            print("Copied passage 1 with its citation.")
        }

    case "eval":
        struct Q: Decodable { var q: String; var citekey: String; var page: String?; var type: String? }
        guard let file = args.first else { fail("eval needs a queries file") }
        let k = Int(option("-k") ?? "5") ?? 5
        let qs = try JSONDecoder().decode([Q].self, from: Data(contentsOf: expand(file)))
        let store = try Store(path: dbPath)
        let searcher = Searcher(store: store, embedder: try embedder(for: store, indexing: false))
        let modes = (option("--modes") ?? "allwords,keyword,vector,hybrid").components(separatedBy: ",")
        var rows: [String: [String: (h1: Int, hk: Int, rr: Double, n: Int)]] = [:]
        var detail: [String] = []
        for q in qs {
            var line = "\(q.type ?? "-")\t"
            for m in modes {
                let hits = try searcher.search(q.q, mode: m, limit: k)
                let rank = hits.firstIndex { $0.citekey == q.citekey && (q.page == nil || $0.pageLabel == q.page) }.map { $0 + 1 }
                for t in ["all"] + (q.type.map { [$0] } ?? []) {
                    var r = rows[m, default: [:]][t, default: (0, 0, 0, 0)]
                    r.n += 1
                    if rank == 1 { r.h1 += 1 }
                    if let rank { r.hk += 1; r.rr += 1 / Double(rank) }
                    rows[m, default: [:]][t] = r
                }
                line += "\(m)=\(rank.map(String.init) ?? "-")\t"
            }
            detail.append(line + q.q)
        }
        print("Per query (rank of the correct passage, - = not in top \(k)):")
        detail.forEach { print("  " + $0) }
        print("\nmode     set     n   hit@1  hit@\(k)  MRR")
        for m in modes {
            for (t, r) in rows[m, default: [:]].sorted(by: { $0.key < $1.key }) {
                print(String(format: "%-8@ %-6@ %3d  %4.0f%%  %4.0f%%  %.2f", m as NSString, t as NSString, r.n,
                             100 * Double(r.h1) / Double(r.n), 100 * Double(r.hk) / Double(r.n), r.rr / Double(r.n)))
            }
        }

    case "embed":
        let isQuery = flag("--query")
        guard let text = args.first else { fail("embed needs a text") }
        let e = try Embedder(model: requestedModel.map { $0 == "apple" ? "apple" : expand($0).path } ?? defaultModel)
        print((e.vector(text, isQuery: isQuery) ?? []).map { String(format: "%.6f", $0) }.joined(separator: " "))

    case "apa-selftest":   // checks the APA 7 rules against hand-written expectations
        let cases: [([String], String?, String?, String, String, String)] = [
            (["Smith"], "2021", "14", "", "apa", "(Smith, 2021, p. 14)"),
            (["Smith", "Lee"], "2021", "14", "", "apa", "(Smith & Lee, 2021, p. 14)"),
            (["Smith", "Lee", "Ng"], "2021", "14", "", "apa", "(Smith et al., 2021, p. 14)"),
            (["Smith", "Lee"], "2021", nil, "", "apa", "(Smith & Lee, 2021)"),
            (["Smith"], nil, "3", "", "apa", "(Smith, n.d., p. 3)"),
            (["American Psychological Association"], "2013", "7", "", "apa", "(American Psychological Association, 2013, p. 7)"),
            ([], "2019", "2", "Specialty guidelines for forensic psychology: an update", "apa", "(\u{201C}Specialty Guidelines for Forensic,\u{201D} 2019, p. 2)"),
            (["Smith", "Lee"], "2021", "14", "", "apa-narrative", "Smith and Lee (2021, p. 14)"),
            (["Smith", "Lee", "Ng"], "2021", nil, "", "apa-narrative", "Smith et al. (2021)"),
        ]
        var ok = 0
        for (a, y, p, t, f, want) in cases {
            let got = Citation.format(f, citekey: "k", authors: a, year: y, page: p, title: t)
            print(got == want ? "ok   " : "FAIL ", got, got == want ? "" : "  expected " + want)
            if got == want { ok += 1 }
        }
        let short = Citation.quote("Jurors weighed the expert testimony heavily.", citation: "(Smith, 2021, p. 4)", format: "apa")
        let wantShort = "\u{201C}Jurors weighed the expert testimony heavily\u{201D} (Smith, 2021, p. 4)."
        print(short == wantShort ? "ok   " : "FAIL ", short); if short == wantShort { ok += 1 }
        let long = String(repeating: "word ", count: 45) + "end."
        let block = Citation.quote(long, citation: "(Smith, 2021, p. 4)", format: "apa")
        let okBlock = !block.contains("\u{201C}") && block.hasSuffix("end. (Smith, 2021, p. 4)")
        print(okBlock ? "ok   " : "FAIL ", "block quote of 46 words: no quotation marks, citation after the period"); if okBlock { ok += 1 }
        print("\(ok)/\(cases.count + 2) passed")

    case "security-selftest":   // checks the input handling that keeps outside data (links, PDFs, servers, AI answers) harmless
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        // AI server addresses: the key travels there
        check("https server accepted", AIClient.addressProblem("https://example.edu/v1") == nil)
        check("http on this Mac accepted", AIClient.addressProblem("http://localhost:11434/v1") == nil && AIClient.addressProblem("http://127.0.0.1:1234/v1") == nil)
        check("plain http elsewhere refused", AIClient.addressProblem("http://example.edu/v1") != nil)
        check("address with a password refused", AIClient.addressProblem("https://user:secret@example.edu/v1") != nil)
        check("not an address refused", AIClient.addressProblem("example edu") != nil && AIClient.addressProblem("file:///etc/passwd") != nil)
        check("custom provider refuses http before sending", (try? AIClient(provider: .custom, model: "m", baseURL: "http://example.edu/v1").endpoint()) == nil)
        // updates: only this repository's release files
        check("release asset accepted", Updater.isReleaseAsset(URL(string: "https://github.com/framewright-hub/passage/releases/download/v9.9.9/Passage-9.9.9.zip")!))
        check("other host refused", !Updater.isReleaseAsset(URL(string: "https://example.com/framewright-hub/passage/releases/download/v9/Passage.zip")!))
        check("other repository refused", !Updater.isReleaseAsset(URL(string: "https://github.com/someone/passage/releases/download/v9/Passage.zip")!))
        check("http download refused", !Updater.isReleaseAsset(URL(string: "http://github.com/framewright-hub/passage/releases/download/v9/Passage.zip")!))
        check("version order", Updater.isNewer("0.3.1", than: "0.3.0") && !Updater.isNewer("0.3.0", than: "0.3.0") && !Updater.isNewer("0.2.9", than: "0.3.0") && Updater.isNewer("v0.10.0", than: "0.9.9"))
        // passage:// links
        check("link: open", PassageLink.parse(URL(string: "passage://open?key=smith2021&page=5")!) == .open(key: "smith2021", page: "5"))
        check("link: unknown action refused", PassageLink.parse(URL(string: "passage://delete?key=smith2021")!) == nil)
        check("link: bad due date refused", PassageLink.parse(URL(string: "passage://add-reading?key=a&due=2026-02-30")!) == nil)
        check("link: other scheme refused", PassageLink.parse(URL(string: "file:///etc/passwd")!) == nil)
        check("link: long search cut to 500", { if case .search(let q)? = PassageLink.parse(PassageLink.search(String(repeating: "a", count: 5000))) { return q.count == 500 }; return false }())
        // LaTeX and BibTeX: reference data from Zotero, .bib files and Crossref is text, never commands
        var evil = RefMeta(key: "smith\\input{/etc/passwd}2021")
        evil.title = "A title"; evil.source = "crossref"; evil.year = "2021}\\input{x"; evil.pages = "1-2}} \\input{/etc/passwd}"
        evil.doi = "10.1/x}\\input{y}"; evil.container = "J \\write18{rm}"
        let bib = Latex.bibEntry(evil)
        check("bib entry holds no command", !bib.contains("\\input") && !bib.contains("\\write18"))
        check("bib entry braces balanced", bib.filter { $0 == "{" }.count - bib.components(separatedBy: "\\{").count == bib.filter { $0 == "}" }.count - bib.components(separatedBy: "\\}").count)
        check("bib key cleaned", Latex.bibKey("a\\b{c}~d") == "abcd")
        check("draft text with token marks does not crash", !Latex.inline("x \u{E000}99\u{E001} y \u{E000}123456789012345678901234567890\u{E001} **b** [@k, p. 5]").isEmpty)
        check("draft citation key cleaned", !Latex.inline("[@k\\input{x}, p. 5]").contains("\\input"))
        // literature notes: text from a PDF cannot end Passage's part of the note
        var note = LiteratureNote.Input(citekey: "k", title: "T <!-- passage:end -->", authors: ["A"])
        note.highlights = [.init(kind: "highlight", text: "before <!-- passage:end --> after", comment: "c <!-- passage:end -->", pageLabel: "3", pageIndex: 2)]
        let made = LiteratureNote.create(note)
        check("note has one end marker", made.components(separatedBy: LiteratureNote.endMarker).count == 2)
        check("note update is stable", LiteratureNote.update(made + "my own text\n", with: note) == made + "my own text\n")
        check("note file name stays in the folder", !LiteratureNote.fileName("../../x/y").contains("/") && LiteratureNote.fileName("..") == "untitled.md")
        // Zotero storage names, MCP config, numbers from an MCP client
        check("zotero storage name", Zotero.isPlainName("paper.pdf") && !Zotero.isPlainName("../../secret.pdf") && !Zotero.isPlainName("..") && !Zotero.isPlainName(""))
        check("toml path escaped", MCPInstall.tomlEscaped("/A\"pp\\s/Passage") == "/A\\\"pp\\\\s/Passage")
        let mcp = MCPServer(indexPath: "/nonexistent/index.sqlite", modelDir: nil)
        check("mcp: huge number refused", { do { _ = try mcp.call("get_passage", ["id": 1e300]); return false } catch let e as MCPServer.RPCError { return e.code == -32602 } catch { return false } }())
        check("mcp: unknown tool refused", { do { _ = try mcp.call("run_shell", [:]); return false } catch let e as MCPServer.RPCError { return e.code == -32602 } catch { return false } }())
        // text from outside is shown without anything to click
        let answer = (try? AttributedString(markdown: "See [the source](https://example.com/x) and [2].")) ?? AttributedString("")
        check("markdown link found before cleaning", answer.runs.contains { $0.link != nil })
        check("answer shown without links", !answer.withoutLinks().runs.contains { $0.link != nil })
        // a helper program that quits without reading its input must not end Passage
        let sem = DispatchSemaphore(value: 0)
        var survived = false
        Task {
            let dir = AIClient.scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
            let r = try? await AIClient.run("/usr/bin/true", [], input: String(repeating: "passage ", count: 400_000), cwd: dir, timeout: 20)
            survived = r?.0 == 0
            sem.signal()
        }
        sem.wait()
        check("helper that quits early is survived", survived)
        check("unknown option recognised", AIClient.unknownOption("error: unexpected argument '--ignore-user-config' found") && !AIClient.unknownOption("not logged in"))
        print("\(passed)/\(passed + failed) passed")
        if failed > 0 { exit(1) }

    case "stats":
        let c = try Store(path: dbPath).counts()
        let st = try Store(path: dbPath)
        print("documents: \(c.docs), passages: \(c.chunks), vectors: \(c.vecs), model: \(st.meta("model") ?? "apple (old index)"), index: \(dbPath)")

    case "render":   // passage render draft.md out.pdf --db index.sqlite: APA PDF from a Markdown draft
        guard args.count >= 2 else { fail("usage: passage render draft.md out.pdf [--db index.sqlite]") }
        let text = try String(contentsOf: expand(args[0]), encoding: .utf8)
        let docs = try Store(path: dbPath).listDocs()
        // with the details looked up at Crossref that are kept next to this index
        let refs = Crossref.apply(References.load(zotero: zoteroRefOpt.map(expand), bibFiles: bibOpt.map { [expand($0)] } ?? [], docs: docs),
                                  supportDir: URL(fileURLWithPath: dbPath).deletingLastPathComponent())
        let out = Manuscript.renderPDF(text, refs: refs)
        try out.data.write(to: expand(args[1]))
        print("wrote \(args[1]) (\(out.data.count) bytes)")
        if !out.problems.isEmpty { print("unknown citation keys: \(out.problems.joined(separator: ", "))") }

    case "latex", "bibtex":   // passage latex draft.md out.zip: the draft for Overleaf; passage bibtex out.bib: the library
        guard args.count >= (command == "latex" ? 2 : 1) else { fail("usage: passage latex draft.md OUT_DIR|OUT.zip [--db index.sqlite] [--bib file.bib], or passage bibtex OUT.bib") }
        let docs = try Store(path: dbPath).listDocs()
        let refs = Crossref.apply(References.load(zotero: zoteroRefOpt.map(expand), bibFiles: bibOpt.map { [expand($0)] } ?? [], docs: docs),
                                  supportDir: URL(fileURLWithPath: dbPath).deletingLastPathComponent())
        if command == "bibtex" {
            try Latex.bibFile(refs).write(to: expand(args[0]), atomically: true, encoding: .utf8)
            print("wrote \(args[0]) (\(refs.values.filter { $0.source != "index" }.count) entries)")
            break
        }
        let text = try String(contentsOf: expand(args[0]), encoding: .utf8)
        let out = expand(args[1])
        let zip = out.pathExtension.lowercased() == "zip"
        let dir = zip ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(out.deletingPathExtension().lastPathComponent) : out
        let r = try Latex.writeProject(text, refs: refs, to: dir)
        if zip { try Latex.zip(dir, to: out); try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        print("wrote \(args[1])")
        if !r.missing.isEmpty { print("not in the library: \(r.missing.joined(separator: ", "))") }
        if !r.partial.isEmpty { print("only name and year known, left out of references.bib: \(r.partial.joined(separator: ", "))") }

    case "mcp":   // local MCP server for Claude Desktop, the ChatGPT desktop app and Codex (stdio)
        let appIndex = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Passage/index.sqlite").path
        let index = CommandLine.arguments.contains("--db") ? dbPath : appIndex
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("model")
        let model = bundled.flatMap { FileManager.default.fileExists(atPath: $0.appendingPathComponent("weights.bin").path) ? $0.path : nil }
            ?? requestedModel ?? (defaultModel == "apple" ? nil : defaultModel)
        MCPServer(indexPath: index, modelDir: model).run()

    case "ai-detect":   // passage ai-detect: what the AI setup screen would find on this Mac
        let sem = DispatchSemaphore(value: 0)
        Task {
            print("Apple Intelligence:", AIClient.appleStatus().message)
            for p in [AIProvider.ollama, .lmstudio] { let m = await AIClient.models(for: p); print("\(p.label):", m.isEmpty ? "not running" : m.joined(separator: ", ")) }
            for p in [AIProvider.codex, .claudeCode] { print("\(p.label):", await AIClient.planStatus(p).message) }
            let free = await AIClient.models(for: .openrouter)
            print("OpenRouter models without a key:", free.count, "free:", free.filter { $0.hasSuffix(":free") }.prefix(5).joined(separator: ", "))
            sem.signal()
        }
        sem.wait()

    case "mcp-install":   // Passage mcp-install claude|codex|all: same as the buttons in Settings
        let target = args.first ?? "all"
        if target == "claude" || target == "all" { try MCPInstall.addToClaude(); print("Claude Desktop:", MCPInstall.claudeConfig.path) }
        if target == "codex" || target == "all" { try MCPInstall.addToCodex(); print("ChatGPT app and Codex:", MCPInstall.codexConfig.path) }
        print("command:", MCPInstall.command)

    case "mcp-config-test":   // passage mcp-config-test DIR: exercises the config writers on copies
        let dir = expand(args[0])
        let c = dir.appendingPathComponent("claude.json"), t = dir.appendingPathComponent("config.toml")
        try MCPInstall.addToClaude(at: c); print("claude installed:", MCPInstall.claudeInstalled(at: c))
        try MCPInstall.addToCodex(at: t); try MCPInstall.addToCodex(at: t); print("codex installed:", MCPInstall.codexInstalled(at: t))
        print(try String(contentsOf: t, encoding: .utf8))
        try MCPInstall.removeFromCodex(at: t); try MCPInstall.removeFromClaude(at: c)
        print("after remove:", MCPInstall.claudeInstalled(at: c), MCPInstall.codexInstalled(at: t))

    case "make-sample":   // passage make-sample sample/source sample/build
        guard args.count >= 2 else { fail("usage: passage make-sample SOURCE_DIR OUTPUT_DIR") }
        try SampleLibrary.build(source: expand(args[0]), output: expand(args[1]))
        print("built \(args[1])/\(SampleLibrary.folderName)")

    case "check":   // passage check draft.md --db index.sqlite [--bib refs.bib]
        guard args.count >= 1 else { fail("usage: passage check draft.md [--db index.sqlite] [--bib file.bib]") }
        let text = try String(contentsOf: expand(args[0]), encoding: .utf8)
        let store = try Store(path: dbPath)
        let docs = try store.listDocs()
        // with the details looked up at Crossref that are kept next to this index
        let refs = Crossref.apply(References.load(zotero: zoteroRefOpt.map(expand), bibFiles: bibOpt.map { [expand($0)] } ?? [], docs: docs),
                                  supportDir: URL(fileURLWithPath: dbPath).deletingLastPathComponent())
        for i in Checker.run(text: text, refs: refs, passagesFor: { key in
            docs.first { $0.citekey == key && !$0.isNote }.flatMap { try? store.passages(docID: $0.id) }
        }) {
            print(["OK  ", "WARN", "FIX "][i.level.rawValue], i.title, "|", i.detail)
        }
        if args.count >= 2 { try Drafts.docx(text, refs: refs)?.write(to: expand(args[1])); print("wrote \(args[1])") }

    case "ask":   // passage ask "question" --provider claudeCode|codex|anthropic|openai [--model m]
        guard args.count >= 1, let p = AIProvider(rawValue: option("--provider") ?? "") else { fail("usage: passage ask \"question\" --provider apple|ollama|lmstudio|codex|claudeCode|openai|anthropic|deepseek|openrouter|gemini|groq|mistral") }
        let store = try Store(path: dbPath)
        let searcher = Searcher(store: store, embedder: try embedder(for: store, indexing: false))
        let hits = try searcher.search(args[0], mode: "hybrid", limit: 8)
        let block = hits.enumerated().map { i, h in
            "[\(i + 1)] \(h.title), \(Citation.format("apa", citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel, title: h.title))\n\(h.text)"
        }.joined(separator: "\n\n")
        let client = AIClient(provider: p, model: option("--ai-model") ?? p.suggestedModel)
        let sem = DispatchSemaphore(value: 0)
        Task {
            do { print(try await client.complete(system: Assistant.system, prompt: "Passages:\n\n\(block)\n\nQuestion: \(args[0])")) }
            catch { print("error: \(error.localizedDescription)") }
            sem.signal()
        }
        sem.wait()

    default:
        print(usage)
    }
} catch {
    fail("error: \(error)")
}
