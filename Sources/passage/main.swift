import CryptoKit
import Foundation
import AppKit
import PDFKit

let usage = """
passage: find a half-remembered passage in your papers and cite it (local, no cloud)

  passage inspect-pdf FILE [--ocria] [--tables]   inspect locally without changing the library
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
if CommandLine.arguments.contains("--tables") { Extract.readTables = true }   // index: also read tables from page images
Extract.useOCRia = flag("--ocria")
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
    if indexing { try store.setMeta("model", wanted); try store.setMeta("extract", Extract.version) }
    return e
}

do {
    switch command {
    case "inspect-pdf":
        guard let file = args.first, let result = Extract.pdf(at:expand(file)) else { fail("Expected readable PDF") }
        print("pages=\(result.pageCount) scanned=\(result.ocrPages)")
        for i in result.engines.keys.sorted() { print("page=\(i+1) engine=\(result.engines[i]!)") }
        for c in result.chunks { print("[\((c.pageIndex ?? -1) + 1) \(c.kind)] \(c.text)") }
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

    case "claims":   // passage claims draft.md --db index.sqlite: which sentences need a source, and what could support them
        guard let file = args.first, let draft = try? String(contentsOfFile: (file as NSString).expandingTildeInPath, encoding: .utf8) else { fail("claims needs a draft file") }
        let store = try Store(path: dbPath)
        let searcher = Searcher(store: store, embedder: try embedder(for: store, indexing: false))
        let docs = (try? store.listDocs()) ?? []
        let found = Claims.analyze(text: draft, searcher: searcher, hasPDF: { k in docs.contains { $0.citekey == k && !$0.isNote } })
        for f in found {
            print("[\(f.status.rawValue)] \(f.sentence.plain.prefix(110))")
            for h in f.evidence { print(String(format: "     %.3f  %@, p. %@: %@", h.score, h.citekey, h.pageLabel ?? "?", String(h.text.prefix(90)))) }
        }
        print("\(found.count) findings in \(Claims.sentences(in: draft).count) sentences")

    case "map":   // passage map --db index.sqlite: groups of works that are about the same things
        let store = try Store(path: dbPath)
        let e = try embedder(for: store, indexing: false)
        let cents = try store.centroids(dim: e.dim)
        let edges = PaperMap.edges(centroids: cents)
        let docs = (try? store.listDocs()) ?? []
        for (i, g) in PaperMap.groups(ids: cents.map { $0.id }, edges: edges).enumerated() {
            print("group \(i + 1) (\(g.count))")
            for id in g { print("   \(docs.first { $0.id == id }?.title.prefix(90) ?? "?")") }
        }
        print("\(cents.count) works placed, \(edges.count) links")

    case "tables":   // passage tables paper.pdf [page]: the tables Vision reads from a PDF, as Markdown
        guard let file = args.first, let doc = PDFDocument(url: expand(file)) else { fail("tables needs a PDF file") }
        let only = args.count > 1 ? Int(args[1]) : nil
        var found = 0
        for pi in 0..<doc.pageCount where only == nil || only == pi + 1 {
            guard let page = doc.page(at: pi) else { continue }
            let lines = (page.string ?? "").components(separatedBy: .newlines)
            if only == nil && !Tables.looksTabular(lines: lines) { continue }
            for t in Extract.tables(on: page) { found += 1; print("--- page \(pi + 1)\n\(Tables.markdown(t))\n") }
        }
        print("\(found) tables")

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
        // D1: page headings, author lines and running heads stay out of quotes
        var extra = 0
        func expect(_ name: String, _ good: Bool) { extra += 1; print(good ? "ok   " : "FAIL ", name); if good { ok += 1 } }
        let page1 = ["Expert Testimony and Juror Reasoning", "Mei Chen and Daniel Okafor", "University of Somewhere",
                     "Abstract", "Many courts now read jurors their instructions before the", "trial begins. Jurors weighed the evidence.",
                     "1. Introduction", "Courts differ in how they instruct", "jurors about expert evidence.", "3"]
        let body1 = Extract.clean(Extract.bodyLines(page1, firstPage: true).joined(separator: "\n"))
        expect("first page starts at the abstract text", body1.hasPrefix("Many courts now read jurors"))
        expect("author line and headings left out", !body1.contains("Okafor") && !body1.contains("Introduction") && !body1.contains("Abstract"))
        expect("page number left out", !body1.hasSuffix(" 3"))
        let inline = Extract.bodyLines(["Many courts now read jurors.", "Abstract: Courts differ in how they", "instruct jurors."], firstPage: true)
        expect("abstract on the same line keeps its text", inline.first == "Courts differ in how they")
        let mid = ["The findings were first reported by", "Smith and Lee", "Okafor in 2019 and confirmed later."]
        expect("short line inside a paragraph kept", Extract.bodyLines(mid, firstPage: false).count == 3)
        let column = ["Jurors in the second group", "Read the expert report before", "the trial began and rated it."]
        expect("first line of a narrow column kept", Extract.bodyLines(column, firstPage: false).count == 3)
        let sections = ["The sample is described below.", "2. Method", "Participants", "Forty students took part in the study and were paid."]
        expect("two headings in a row left out", Extract.bodyLines(sections, firstPage: false) == [sections[0], sections[3]])
        let bodies = ["Jurors read the report twice.", "Experts disagreed on the method.", "The court ruled in March.", "Nobody appealed the verdict."]
        let pages = (1...4).map { ["Journal of Legal Psychology, Vol. \($0)", bodies[$0 - 1], "Downloaded by Somebody \($0)"] }
        let rep = Extract.repeatedLines(pages)
        expect("running head and footer found", rep.contains(Extract.lineKey("Journal of Legal Psychology, Vol. 9")) && rep.count == 2)
        expect("running head left out", Extract.bodyLines(pages[1], firstPage: false, repeated: rep) == [bodies[1]])
        // D2: a page that is not in the cited PDF, quoted or not
        let cites = Checker.pagedCitations(in: "Shown before [@rossi2021bias, p. 9]. Also [see @a, pp. 3\u{2013}4; @b, p. 7] and [@c].")
        expect("citations with pages found", cites.map { "\($0.key) \($0.page)" } == ["rossi2021bias 9", "a 3\u{2013}4", "b 7"])
        expect("page 9 of a 2-page PDF is an error", Checker.pageProblem("9", labels: ["1", "1", "2"])?.sure == true)
        expect("page within the PDF passes", Checker.pageProblem("2", labels: ["1", "2"]) == nil)
        expect("journal numbering only warns", Checker.pageProblem("12", labels: ["245", "246"])?.sure == false)
        expect("page labels that are not numbers are not judged", Checker.pageProblem("9", labels: ["i", "ii"]) == nil)
        print("\(ok)/\(cases.count + 2 + extra) passed")

    case "comfort-selftest":   // checks the 0.7 features that need no window: year filter, excluded folders, shortcut, context
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        func hit(_ kind: String, _ key: String, _ year: String?) -> Hit {
            Hit(chunkID: 1, score: 0, kind: kind, text: "t", comment: nil, pageLabel: "1", pageIndex: 0, title: "T", authors: ["A"], year: year, citekey: key, path: "/x.pdf")
        }
        let paper = hit("text", "a2015x", "2015"), mark = hit("highlight", "a2015x", "2015"), note = hit("text", "note:n", nil), old = hit("text", "b1999y", "1999"), undated = hit("text", "c", nil)
        check("filter: inactive keeps everything", HitFilter().apply([paper, note, old]).count == 3)
        check("filter: from 2010 drops 1999", HitFilter(fromYear: 2010).apply([paper, old]).map(\.citekey) == ["a2015x"])
        check("filter: up to 2005 keeps only 1999", HitFilter(toYear: 2005).apply([paper, old]).map(\.citekey) == ["b1999y"])
        check("filter: a range of one year", HitFilter(fromYear: 2015, toYear: 2015).matches(paper) && !HitFilter(fromYear: 2015, toYear: 2015).matches(old))
        check("filter: notes pass a year range", HitFilter(fromYear: 2020).matches(note))
        check("filter: undated work is left out of a range", !HitFilter(fromYear: 2000).matches(undated))
        check("filter: highlights only", HitFilter(kind: "highlights").apply([paper, mark, note]).count == 1)
        check("filter: papers exclude notes and highlights", HitFilter(kind: "papers").apply([paper, mark, note]).count == 1)
        check("filter: notes only", HitFilter(kind: "notes").apply([paper, note]).count == 1)
        check("filter: a year given as 2015a reads as 2015", HitFilter(fromYear: 2015, toYear: 2015).matches(hit("text", "k", "2015a")))
        let ex = ["/Users/x/Papers/Interviews"]
        check("exclude: the folder itself", Exclusions.isExcluded("/Users/x/Papers/Interviews", folders: ex))
        check("exclude: a file inside", Exclusions.isExcluded("/Users/x/Papers/Interviews/a/b.pdf", folders: ex))
        check("exclude: a sibling with the same prefix is not excluded", !Exclusions.isExcluded("/Users/x/Papers/Interviews 2/a.pdf", folders: ex))
        check("exclude: a parent is not excluded", !Exclusions.isExcluded("/Users/x/Papers/a.pdf", folders: ex))
        check("exclude: trailing slash and dots in the folder", Exclusions.isExcluded("/Users/x/Papers/Interviews/a.pdf", folders: ["/Users/x/Papers/../Papers/Interviews/"]))
        check("exclude: an empty entry excludes nothing", !Exclusions.isExcluded("/a.pdf", folders: [""]))
        check("shortcut: default is Control-Option-Space", HotKeySpec.controlOption.name == "Control-Option-Space")
        check("shortcut: Command-Shift-Space name", HotKeySpec.commandShift.name == "Shift-Command-Space")
        check("shortcut: Command-Space conflicts when Spotlight is on (not listed)", HotKeySpec.commandSpace.conflict(symbolic: nil) == "Spotlight")
        check("shortcut: Command-Space is free when Spotlight is off", HotKeySpec.commandSpace.conflict(symbolic: ["64": ["enabled": false]]) == nil)
        check("shortcut: Command-Space conflicts when Spotlight is on", HotKeySpec.commandSpace.conflict(symbolic: ["64": ["enabled": true]]) == "Spotlight")
        check("shortcut: Control-Option-Space never conflicts", HotKeySpec.controlOption.conflict(symbolic: nil) == nil)
        check("shortcut: no modifier is refused", !HotKeySpec(keyCode: 49, modifiers: 0).isUsable)
        check("shortcut: survives saving", (try? JSONDecoder().decode(HotKeySpec.self, from: JSONEncoder().encode(HotKeySpec.commandSpace))) == .commandSpace)
        // context: three passages and a highlight in one paper
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("passage-comfort-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let store = try? Store(path: dir.appendingPathComponent("i.sqlite").path) {
            let meta = DocMeta(source: "folder", path: "/p.pdf", key: nil, title: "P", authors: ["Lee"], year: "2020", citekey: "lee2020p", mtime: 1)
            let chunks = [Chunk(kind: "text", pageLabel: "1", pageIndex: 0, text: "first", comment: nil, sentences: []),
                          Chunk(kind: "text", pageLabel: "2", pageIndex: 1, text: "second", comment: nil, sentences: []),
                          Chunk(kind: "highlight", pageLabel: "2", pageIndex: 1, text: "marked", comment: "why", sentences: []),
                          Chunk(kind: "text", pageLabel: "3", pageIndex: 2, text: "third", comment: nil, sentences: [])]
            try? store.write(doc: meta, chunks: chunks, vectors: [[], [], [], []])
            let ids = (try? store.db.prepare("SELECT id FROM chunks ORDER BY id")).map { s -> [Int64] in var a: [Int64] = []; while s.step() { a.append(s.int(0)) }; return a } ?? []
            if ids.count == 4 {
                let c = store.context(of: ids[1])
                check("context: passage before", c.before?.text == "first")
                check("context: passage after skips the highlight", c.after?.text == "third")
                check("context: highlight on the same page", c.marks.map(\.text) == ["marked"] && c.marks.first?.comment == "why")
                check("context: first passage has nothing before", store.context(of: ids[0]).before == nil)
            } else { check("context: test index written", false) }
        } else { check("context: test index opened", false) }
        try? FileManager.default.removeItem(at: dir)
        print("\(passed)/\(passed + failed) passed")
        if failed > 0 { exit(1) }

    case "sources-selftest":   // checks the 0.8 features that need no window: sentences, claims, disagreement, chapters, revisit, legal
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        let draft = """
        ---
        title: Test
        ---
        # Heading

        Jurors weigh confident witnesses heavily [@loftus1996, p. 4]. Smith et al. found that 40% of lineups failed (e.g. in 2019). Is this a question? Yes, and it ends here.

        > A block quote that is not a sentence of the writer. [@a, p. 1]

        - a list item that is skipped

        Final sentence with a decimal 3.5 in it and a citation [@b, p. 2].
        """
        let ss = Claims.sentences(in: draft)
        check("sentences: heading, quote and list are left out", ss.count == 5)
        check("sentences: citation with p. does not split", ss.first?.text == "Jurors weigh confident witnesses heavily [@loftus1996, p. 4].")
        check("sentences: keys are read", ss.first?.keys == ["loftus1996"])
        check("sentences: plain drops the citation", ss.first?.plain == "Jurors weigh confident witnesses heavily .")
        check("sentences: et al. and e.g. do not split", ss.contains { $0.text.hasPrefix("Smith et al. found") && $0.text.hasSuffix("(e.g. in 2019).") })
        check("sentences: decimal does not split", ss.last?.text.hasPrefix("Final sentence with a decimal 3.5") == true)
        check("claim: a percentage is a claim", Claims.looksLikeClaim("Forty percent of the lineups in the sample were unfair to the suspect"))
        check("claim: a question is not", !Claims.looksLikeClaim("Why did the lineups in the sample fail so often in practice?"))
        check("claim: a short sentence is not", !Claims.looksLikeClaim("Studies show this."))
        let sent = ss[0]
        let text1 = "Intro. Jurors weigh confident witnesses heavily. Next."
        check("insert: citation goes before the full stop", Claims.inserting(citation: "[@k, p. 3]", into: text1, after: Claims.Sentence(text: "Jurors weigh confident witnesses heavily.", plain: "", keys: [])) == "Intro. Jurors weigh confident witnesses heavily [@k, p. 3]. Next.")
        check("insert: a sentence not in the draft changes nothing", Claims.inserting(citation: "[@k]", into: text1, after: sent) == nil)
        check("disagree: more versus less", Disagreement.opposed("Confidence ratings increased after the feedback.", "Confidence ratings decreased after the feedback.") != nil)
        check("disagree: effect versus no effect", Disagreement.opposed("The training improved accuracy.", "The training did not improve accuracy.") != nil)
        check("disagree: same direction is not flagged", Disagreement.opposed("Accuracy increased with training.", "Training raised accuracy, which increased.") == nil)
        check("disagree: two negations cancel", !Disagreement.polarity("It was not unlikely, not impossible").negated)
        var book = ChapterBook()
        let c1 = book.add("2. Eyewitness memory")
        check("chapters: add", c1 != nil && book.chapters.count == 1)
        check("chapters: same name twice is refused", book.add("2. eyewitness memory") == nil)
        let h = Hit(chunkID: 5, score: 0, kind: "highlight", text: "Confidence is a weak signal of accuracy.", comment: "use in ch. 2", pageLabel: "4", pageIndex: 3, title: "Wixted", authors: ["Wixted"], year: "2017", citekey: "wixted2017", path: "/w.pdf")
        book.file(h, under: c1!.id)
        check("chapters: filed highlight is found again", book.chapter(of: h)?.id == c1!.id)
        var h2 = h; h2.chunkID = 99   // the same highlight after the library was read again
        check("chapters: survives a new passage id", book.chapter(of: h2)?.id == c1!.id)
        let md = book.markdown(chapter: c1!, hits: [h]) { "[@\($0.citekey), p. \($0.pageLabel ?? "")]" }
        check("chapters: markdown has quote, citation and note", md.contains("> Confidence is a weak signal of accuracy. [@wixted2017, p. 4]") && md.contains("*My note:* use in ch. 2"))
        book.remove(c1!.id)
        check("chapters: deleting a chapter unfiles its highlights", book.chapter(of: h) == nil && book.filed.isEmpty)
        check("chapters: survives saving", (try? JSONDecoder().decode(ChapterBook.self, from: JSONEncoder().encode(book))) == book)
        let keys = ["a", "b", "c", "d", "e"]
        let day1 = Resurface.pick(keys: keys, seen: [:], day: "2026-12-08", count: 3)
        check("revisit: three different picks", Set(day1).count == 3)
        check("revisit: the same all day", day1 == Resurface.pick(keys: keys, seen: [:], day: "2026-12-08", count: 3))
        var seen: [String: String] = [:]
        for k in day1 { seen[k] = "2026-12-08" }
        let day2 = Resurface.pick(keys: keys, seen: seen, day: "2026-12-09", count: 2)
        check("revisit: next day brings the ones not shown yet", Set(day2) == Set(keys).subtracting(day1))
        let law = Legal.detect(title: "Daubert v. Merrell Dow Pharmaceuticals, Inc., 509 U.S. 579 (1993)")
        check("legal: name", law?.name == "Daubert v. Merrell Dow Pharmaceuticals, Inc.")
        check("legal: reporter", law?.volume == "509" && law?.reporter == "U.S." && law?.firstPage == "579" && law?.year == "1993")
        check("legal: parenthetical with pin page", law.map { Legal.citation($0, page: "590", narrative: false) } == "(Daubert v. Merrell Dow Pharmaceuticals, Inc., 1993, p. 590)")
        check("legal: narrative", law.map { Legal.citation($0, page: nil, narrative: true) } == "Daubert v. Merrell Dow Pharmaceuticals, Inc. (1993)")
        check("legal: full reference form", law.map { Legal.full($0, page: "590") } == "Daubert v. Merrell Dow Pharmaceuticals, Inc., 509 U.S. 579, 590 (1993)")
        let lower = Legal.detect(title: "United States v. Smith, 123 F.3d 456 (9th Cir. 1999)")
        check("legal: lower court is named", lower?.court == "9th Cir." && lower?.year == "1999" && lower?.reporter == "F.3d")
        check("legal: a journal article is not a case", Legal.detect(title: "Eyewitness identification: a review of the evidence") == nil)
        check("legal: a title with a stray v is not a case", Legal.detect(title: "Memory v2 model for jurors") == nil)
        let pages = Legal.reporterPages(passages: [(1, "Opinion begins here."), (2, "text *585 more text"), (3, "[*586] starts a page"), (4, "continues")], firstPage: "579")
        check("legal: first passage is on the first page", pages[1] == "579")
        check("legal: marker inside a passage applies from the next one", pages[2] == "579" && pages[4] == "586")
        check("legal: marker at the start applies to that passage", pages[3] == "586")
        print("\(passed)/\(passed + failed) passed")
        if failed > 0 { exit(1) }

    case "insight-selftest":   // checks the 0.9 features that need no window or model: digest, map, synthesis
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        check("tags: lowercase, no hash, no duplicates, at most five", PassageDigest.cleanTags(["#Memory", "memory.", " Eyewitness ", "", "a", "b", "c", "d"]) == ["memory", "eyewitness", "a", "b", "c"])
        check("digest: placeholder is not stated", !PassageDigest.isStated(PassageDigest.notStated) && !PassageDigest.isStated("Not reported in the text") && PassageDigest.isStated("Randomised trial"))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("digests-\(UUID().uuidString).json")
        let book = DigestBook(url: tmp)
        book.set(PassageDigest(summary: "S", thesis: "T", method: "M", results: "R", tags: ["x"]), for: "k")
        check("digest book: survives reopening", DigestBook(url: tmp).digest(for: "k")?.summary == "S")
        let perm = ((try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.posixPermissions] as? Int) ?? 0
        check("digest book: file readable only by the user", perm == 0o600)
        try? FileManager.default.removeItem(at: tmp)
        // map
        func unit(_ v: [Float]) -> [Float] { let n = sqrt(v.reduce(0) { $0 + $1 * $1 }); return v.map { $0 / n } }
        let cents: [(id: Int64, vec: [Float])] = [(1, unit([1, 0.1, 0])), (2, unit([1, 0.2, 0])), (3, unit([0, 1, 0.1])), (4, unit([0, 1, 0.2])), (5, unit([0, 0, 1]))]
        let edges = PaperMap.edges(centroids: cents, k: 2, minSimilarity: 0.8)
        check("map: similar works are linked, once", edges.contains { $0.a == 1 && $0.b == 2 } && edges.contains { $0.a == 3 && $0.b == 4 } && Set(edges.map { "\($0.a)-\($0.b)" }).count == edges.count)
        check("map: unrelated work has no edge", !edges.contains { $0.a == 5 || $0.b == 5 })
        let lay = PaperMap.layout(ids: [1, 2, 3, 4, 5], edges: edges)
        check("map: every work placed inside the square", lay.nodes.count == 5 && lay.nodes.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 })
        check("map: same library, same picture", PaperMap.layout(ids: [5, 4, 3, 2, 1], edges: edges) == lay)
        func dist(_ a: Int64, _ b: Int64) -> Double { let p = lay.nodes.first { $0.id == a }!, q = lay.nodes.first { $0.id == b }!; return hypot(p.x - q.x, p.y - q.y) }
        check("map: linked works sit closer than unlinked", dist(1, 2) < dist(1, 3) && dist(3, 4) < dist(2, 4))
        check("map: groups follow the links", PaperMap.groups(ids: [1, 2, 3, 4, 5], edges: edges) == [[1, 2], [3, 4], [5]])
        check("map: one work and none do not crash", PaperMap.layout(ids: [9], edges: []).nodes.count == 1 && PaperMap.layout(ids: [], edges: []).nodes.isEmpty)
        check("centroid: normalised, none for empty", PaperMap.centroid([]) == nil && abs(PaperMap.cosine(PaperMap.centroid([[3, 0], [4, 0]])!, [1, 0]) - 1) < 1e-6)
        // synthesis
        func hit(_ key: String, _ text: String) -> Hit { Hit(chunkID: Int64(text.count), score: 0, kind: "highlight", text: text, comment: nil, pageLabel: "1", pageIndex: 0, title: key.uppercased(), authors: ["A"], year: "2020", citekey: key, path: "/\(key).pdf") }
        let hs = [hit("a", "one"), hit("a", "two words"), hit("b", "three words here"), hit("c", "untagged and unfiled")]
        let tagsOf: [String: [String]] = ["one": ["memory"], "two words": ["memory", "method"], "three words here": ["method"]]
        let syn = Synthesis.build(hits: hs, tags: { tagsOf[$0.text] ?? [] }, chapterOf: { $0.text == "one" ? "Chapter 2" : nil })
        check("synthesis: untagged highlights add no row", syn.rows.map { $0.citekey } == ["a", "b"])
        check("synthesis: counts per theme", syn.columns.contains("#memory") && syn.rows[0].cells[syn.columns.firstIndex(of: "#memory")!] == 2 && syn.rows[1].cells[syn.columns.firstIndex(of: "#memory")!] == 0)
        check("synthesis: chapters are columns too", syn.columns.contains("Chapter 2"))
        check("synthesis: cells keep the highlights behind them", syn.rows[0].hits[syn.columns.firstIndex(of: "#memory")!].count == 2 && syn.hits(inColumn: syn.columns.firstIndex(of: "#method")!).count == 2)
        check("synthesis: chapters come before tags", syn.columns.first == "Chapter 2")
        check("synthesis: tags-only mode drops chapters", !Synthesis.build(hits: hs, tags: { tagsOf[$0.text] ?? [] }, chapterOf: { _ in "Chapter 2" }, mode: .tags).columns.contains("Chapter 2"))
        let csv = syn.csv { "=" + $0 }
        check("csv: header, rows and totals", csv.split(separator: "\n").count == 4 && csv.hasPrefix("\"Work\"") && csv.contains("\"Total\""))
        check("csv: formula cells are neutralised", csv.contains("\"'=a\"") && !csv.contains("\"=a\""))
        // tables read from page boxes
        func grid(_ rows: [[String]], xs: [Double], top: Double = 0.8, width: Double = 0.08) -> [Tables.Box] {
            var out: [Tables.Box] = []
            for (r, row) in rows.enumerated() { for (c, t) in row.enumerated() where !t.isEmpty { out.append(Tables.Box(text: t, x: xs[c], y: top - Double(r) * 0.03, w: width, h: 0.012)) } }
            return out
        }
        let results: [[String]] = [["Model", "R1", "R2"], ["BART", "40.9", "10.1"], ["T5", "35.8", "10.7"], ["PEGASUS", "38.2", "12.6"]]
        let found = Tables.find(in: [Tables.Box(text: "Table 3: Results on the test set.", x: 0.1, y: 0.84, w: 0.5, h: 0.012)] + grid(results, xs: [0.1, 0.4, 0.6]))
        check("tables: a grid of boxes becomes one table", found.count == 1 && found[0].rows.count == 4 && found[0].columns == 3)
        check("tables: caption is kept", found.first?.caption == "Table 3: Results on the test set.")
        check("tables: markdown has header rule and cells", Tables.markdown(found[0]).contains("| Model | R1 | R2 |") && Tables.markdown(found[0]).contains("| BART | 40.9 | 10.1 |"))
        check("tables: one sentence per row, with the header words", Tables.sentences(found[0]).contains("BART: R1 40.9; R2 10.1."))
        let words = [Tables.Box(text: "40.9", x: 0.4, y: 0.5, w: 0.03, h: 0.012), Tables.Box(text: "10.1", x: 0.435, y: 0.5, w: 0.03, h: 0.012), Tables.Box(text: "35.8", x: 0.6, y: 0.5, w: 0.03, h: 0.012)]
        check("tables: close words share a cell, far words do not", Tables.merge(words).map { $0.text } == ["40.9 10.1", "35.8"])
        let prose = (0..<8).flatMap { r in [Tables.Box(text: "this is a long line of running text in the left column", x: 0.1, y: 0.8 - Double(r) * 0.02, w: 0.35, h: 0.012),
                                            Tables.Box(text: "and this is the second column of the same page text", x: 0.55, y: 0.8 - Double(r) * 0.02, w: 0.35, h: 0.012)] }
        check("tables: two-column prose is not a table", Tables.find(in: prose).isEmpty)
        let authors = grid([["Ada Lovelace", "Alan Turing", "Grace Hopper"], ["Analytical Engine Lab", "Bletchley Park", "Navy Research"], ["London, UK", "Bletchley, UK", "Arlington, USA"]], xs: [0.1, 0.4, 0.7], width: 0.2)
        check("tables: author block without numbers is not a table", Tables.find(in: authors).isEmpty)
        check("tables: page with number rows is worth reading", Tables.looksTabular(lines: ["Model 40.9 10.1 25.7", "T5 35.8 10.7 23.8", "BART 40.9 10.1 25.7", "GPT 41.0 12.4 25.8", "text"]))
        check("tables: prose page is not", !Tables.looksTabular(lines: ["This is a paragraph of text about 2020 results.", "Another sentence in the same paragraph.", "And one more."]))
        check("tables: papers filter keeps table passages", HitFilter(fromYear: nil, toYear: nil, kind: "papers").matches(Hit(chunkID: 1, score: 0, kind: "table", text: "t", comment: nil, pageLabel: "1", pageIndex: 0, title: "T", authors: [], year: "2020", citekey: "k", path: "/k.pdf")))
        print("\(passed)/\(passed + failed) passed")
        if failed > 0 { exit(1) }

    case "security-selftest":   // checks the input handling that keeps outside data (links, PDFs, servers, AI answers) harmless
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        // AI server addresses: the key travels there
        check("https server accepted", AIClient.addressProblem("https://example.edu/v1") == nil)
        check("http on this Mac accepted", AIClient.addressProblem("http://localhost:11434/v1") == nil && AIClient.addressProblem("http://127.0.0.1:1234/v1") == nil)
        check("plain http elsewhere refused", AIClient.addressProblem("http://example.edu/v1") != nil)
        // permission to send passages: your own server is asked again for a new host
        check("consent: one key per company provider", AIProvider.openai.consentKey("ai.consent", server: "https://x.org/v1") == "ai.consent.openai"
              && AIProvider.openai.consentKey("ai.consent", server: "") == "ai.consent.openai")
        check("consent: own server keyed by host", AIProvider.custom.consentKey("ai.consent", server: "https://Uni.example.edu/v1")
              == AIProvider.custom.consentKey("ai.consent", server: "https://uni.example.edu/other")
              && AIProvider.custom.consentKey("ai.consent", server: "https://uni.example.edu/v1")
              != AIProvider.custom.consentKey("ai.consent", server: "https://evil.example.com/v1"))
        check("consent: Ollama cloud models have their own permission",
              AIProvider.ollama.consentKey("ai.consent", server: "", model: "gpt-oss:120b-cloud") == "ai.consent.ollama-cloud"
              && AIProvider.ollama.recipient(model: "qwen3-coder:480b-cloud") != nil
              && AIProvider.ollama.recipient(model: "deepseek-v3.1:671b-cloud") != nil
              && AIProvider.ollama.recipient(model: "llama3.2:3b") == nil
              && AIProvider.isOllamaCloud("kimi-k2:1t-cloud") && !AIProvider.isOllamaCloud("cloudy-llama"))
        Consents.record("selftest.consent")
        let recorded = Consents.given("selftest.consent") && Consents.date("selftest.consent") != nil
        Consents.revoke("selftest.consent")
        check("consent: recorded with a date and fully withdrawn", recorded && !Consents.given("selftest.consent") && Consents.date("selftest.consent") == nil)
        check("consent: names shown in Settings > Privacy", Consents.describe("ai.consent.organize.anthropic").use == "Organize with AI"
              && Consents.describe("ai.consent.ollama-cloud").to.contains("ollama.com")
              && Consents.describe("ai.consent.custom.uni.example.edu").to.contains("uni.example.edu"))
        // C2: update signatures
        let signer = Curve25519.Signing.PrivateKey(), zip = Data("Passage-9.9.9.zip".utf8)
        let pub = signer.publicKey.rawRepresentation.base64EncodedString()
        let sig = try! signer.signature(for: zip).base64EncodedString()
        check("update: valid Ed25519 signature accepted", Updater.ed25519Valid(zip, signature: sig, publicKey: pub))
        check("update: changed file refused", !Updater.ed25519Valid(zip + Data([0]), signature: sig, publicKey: pub))
        check("update: other key refused", !Updater.ed25519Valid(zip, signature: sig, publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()))
        check("update: garbage signature refused", !Updater.ed25519Valid(zip, signature: "not base64", publicKey: pub))
        // E4: Move for Me copies the app and keeps an older copy in the Trash
        let mv = FileManager.default.temporaryDirectory.appendingPathComponent("passage-move-\(UUID().uuidString)")
        let src = mv.appendingPathComponent("from/Fake.app"), dst = mv.appendingPathComponent("Apps")
        try? FileManager.default.createDirectory(at: src.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dst.appendingPathComponent("Fake.app"), withIntermediateDirectories: true)
        try? "new".write(to: src.appendingPathComponent("Contents/v"), atomically: true, encoding: .utf8)
        let moved = AppMover.copy(src, into: dst)
        check("move: app copied, older copy replaced", moved == .moved(dst.appendingPathComponent("Fake.app"))
              && (try? String(contentsOf: dst.appendingPathComponent("Fake.app/Contents/v"), encoding: .utf8)) == "new"
              && (try? FileManager.default.contentsOfDirectory(atPath: dst.path))?.count == 1)
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dst.path)
        check("move: read-only folder asks for Finder", AppMover.copy(src, into: dst) == .needsAdmin)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        try? FileManager.default.removeItem(at: mv)
        // C4: Retry-After
        check("crossref: Retry-After read", Crossref.retryAfter(" 5 ") == 5 && Crossref.retryAfter("Wed, 21 Oct") == nil && Crossref.retryAfter(nil) == nil)
        // E1: an MCP entry left by another copy of Passage
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("passage-selftest-\(UUID().uuidString).toml")
        try? "[mcp_servers.passage]\ncommand = \"/Old/Passage.app/Contents/MacOS/Passage\"\nargs = [\"mcp\"]\n".write(to: tmp, atomically: true, encoding: .utf8)
        check("mcp: entry of another copy found", MCPInstall.codexCommand(at: tmp) == "/Old/Passage.app/Contents/MacOS/Passage"
              && !MCPInstall.pointsHere(MCPInstall.codexCommand(at: tmp)) && MCPInstall.pointsHere(MCPInstall.command))
        try? FileManager.default.removeItem(at: tmp)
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
            print(DraftText.line(i))
        }
        if args.count >= 2 { try Drafts.docx(text, refs: refs)?.write(to: expand(args[1])); print("wrote \(args[1])") }

    case "import-draft":   // passage import-draft paper.docx out.md [--db index.sqlite]: a paper started elsewhere as a Markdown draft
        guard args.count >= 2 else { fail("usage: passage import-draft paper.docx out.md [--db index.sqlite]") }
        let docs = (try? Store(path: dbPath).listDocs()) ?? []
        let refs = References.load(zotero: zoteroRefOpt.map(expand), bibFiles: bibOpt.map { [expand($0)] } ?? [], docs: docs)
        let (md, report) = try DraftImport.convert(expand(args[0]), refs: refs)
        try md.write(to: expand(args[1]), atomically: true, encoding: .utf8)
        print(report.summary(file: expand(args[0]).lastPathComponent))

    case "organize-selftest":   // checks Organize with AI, the import of papers and the Check anchors without the AI helper
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if ok { passed += 1 } else { failed += 1 } }
        // reading the AI helper's answer
        check("answer in a code fence", Organizer.parse("Here:\n```json\n{\"assignments\":[{\"id\":1,\"folder\":\"Memory\"},{\"id\":\"2\",\"folder\":\"Methods\"}]}\n```") == [1: "Memory", 2: "Methods"])
        check("answer that is not JSON", Organizer.parse("I cannot do that") == nil && Organizer.parse("{\"assignments\":[]}") == nil)
        check("folder name: slashes, colons, dashes", Organizer.folderName("Eye/witness: Memory \u{2014} 2020") == "Eye witness Memory - 2020")
        // the matrix row from a text answer (all providers but Apple Intelligence, which answers typed)
        check("matrix row from text", AIPrompts.parseMatrix("Sure: {\"sample\": \"40 adults [1]\", \"method\": \"lab [2]\", \"findings\": \"less recall [3]\"} done")
              == ["sample": "40 adults [1]", "method": "lab [2]", "findings": "less recall [3]"])
        check("matrix row without JSON", AIPrompts.parseMatrix("no").isEmpty)
        // passages found by Apple Intelligence's search tool: numbered after the first ones, no repeats, capped
        do {
            func src(_ t: String) -> AskSource { AskSource(n: 0, title: "T", citation: "(A, 2020)", text: t, path: "", pageIndex: nil) }
            let first = (1...5).map { AskSource(n: $0, title: "T", citation: "", text: "first \($0)", path: "", pageIndex: nil) }
            let pool = ["first 2", "new a", "new b", "new c", "new d", "new e", "new f"].map(src)
            let more = AskMore(first: first) { _, _ in pool }
            let sem = DispatchSemaphore(value: 0)
            var outs: [String] = []
            Task { for q in ["a", "b", "c", "d"] { outs.append(await more.next(q)) }; sem.signal() }
            sem.wait()
            check("tool passages numbered 6 to 9", more.found.map(\.n) == [6, 7, 8, 9])
            check("tool skips passages already sent", !more.found.contains { $0.text == "first 2" } && outs[0].hasPrefix("[6] T, (A, 2020)\nnew a"))
            check("tool stops after the limit", more.found.count == AskMore.limit && outs[2].hasPrefix("No more") && outs[3].hasPrefix("No more"))
            more.reset()
            check("reset drops the tool passages", more.found.isEmpty)
            // without the on-device model both Apple paths explain why instead of failing silently
            if !AIClient.appleStatus().ok {
                let c = AIClient(provider: .apple, model: "")
                var answerMsg = "", rowMsg = ""
                let s2 = DispatchSemaphore(value: 0)
                Task {
                    do { _ = try await c.appleAnswer(system: "s", prompt: "p", more: more) } catch { answerMsg = error.localizedDescription }
                    do { _ = try await c.appleMatrixRow(system: "s", prompt: "p") } catch { rowMsg = error.localizedDescription }
                    s2.signal()
                }
                s2.wait()
                check("Apple Intelligence not ready: answer explains (\(answerMsg))", !answerMsg.isEmpty && answerMsg == AIClient.appleStatus().message)
                check("Apple Intelligence not ready: matrix explains", rowMsg == AIClient.appleStatus().message)
            }
        }
        check("folder name: dots and empty", Organizer.folderName("..") == "Other" && Organizer.folderName("  ") == "Other" && Organizer.folderName("../x") == "x")
        check("folder name: length", Organizer.folderName(String(repeating: "a", count: 200)).count <= 60)
        // a new citation never goes inside another one
        let ct = "See [@chen2019instructions, p. 4] and @ortega2023 here."
        check("cite: cursor in a bracketed citation", DraftText.insertionPoint(in: ct, at: 10) == 33)
        check("cite: cursor just after the opening bracket", DraftText.insertionPoint(in: ct, at: 5) == 33)
        check("cite: cursor in a bare key", DraftText.insertionPoint(in: ct, at: 42) == 49)
        check("cite: cursor in plain text", DraftText.insertionPoint(in: ct, at: 2) == 2 && DraftText.insertionPoint(in: ct, at: 34) == 34)
        check("cite: brackets without a key", DraftText.insertionPoint(in: "a [note] b", at: 4) == 4)
        check("cite: bare key before a full stop", DraftText.insertionPoint(in: "As @smith2021.", at: 6) == 13)
        // Word export written by Passage (the iPad's way): a valid package that Word readers open
        check("docx: CRC-32 check value", ZipWriter.crc32(Data("123456789".utf8)) == 0xCBF43926)
        let wref = RefMeta(key: "lee2020", authors: [.init(family: "Lee", given: "Ann")], year: "2020",
                           title: "Memory & confidence", container: "Journal <of> Tests", volume: "3", pages: "1-9", source: "bibtex")
        let wtext = "---\ntitle: Witness Memory\nauthor: A. Student\n---\n# Introduction\n\nWitnesses are **often** wrong [@lee2020, p. 4].\n\n> A long quote.\n\n- first point\n\n## Method\n\nText with *care* and a tab\there."
        let (wdata, wproblems) = WordWriter.docx(wtext, refs: ["lee2020": wref])
        check("docx: no problems with a known key", wproblems.isEmpty)
        let wparts = ["[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "word/_rels/document.xml.rels", "word/document.xml", "word/styles.xml", "word/settings.xml", "word/header1.xml"]
        check("docx: every part is well formed XML", wparts.allSatisfy { p in Zip.entry(p, in: wdata).map { XMLParser(data: $0).parse() } ?? false })
        check("docx: opens in Word's current mode, not Compatibility Mode",
              Zip.entry("word/settings.xml", in: wdata).flatMap { String(data: $0, encoding: .utf8) }?.contains(#"w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15""#) ?? false)
        let wplain = WordReader.text(docx: true, archive: wdata) ?? ""
        check("docx: Passage's own reader reads it back", ["Witness Memory", "Introduction", "(Lee, 2020, p. 4)", "References", "Memory & confidence", "Journal <of> Tests"].allSatisfy { wplain.contains($0) })
        let wsys = try? NSAttributedString(data: wdata, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        check("docx: the macOS Word reader opens it", wsys.map { $0.string.contains("Witnesses are often wrong") && $0.string.contains("References") } ?? false)
        func wtrait(_ word: String, _ t: NSFontDescriptor.SymbolicTraits) -> Bool {
            guard let a = wsys else { return false }
            let r = (a.string as NSString).range(of: word)
            guard r.location != NSNotFound, let f = a.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont else { return false }
            return f.fontDescriptor.symbolicTraits.contains(t)
        }
        check("docx: bold, italic and the bold title come through", wtrait("often", .bold) && wtrait("care", .italic) && wtrait("Witness Memory", .bold) && wtrait("Journal", .italic))
        func wpara(_ word: String) -> NSParagraphStyle? {
            guard let a = wsys else { return nil }
            let r = (a.string as NSString).range(of: word)
            return r.location == NSNotFound ? nil : a.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
        }
        let wdoc = Zip.entry("word/document.xml", in: wdata).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // the macOS reader only knows its own w:first-line="-720" for a hanging indent; Word reads the standard w:hanging
        check("docx: centered heading, indented quote, hanging reference",
              wpara("Introduction")?.alignment == .center && wpara("A long quote").map { $0.headIndent == 36 && $0.firstLineHeadIndent == 36 } == true
              && wdoc.contains(#"<w:ind w:left="720" w:hanging="720"/>"#) && wdoc.contains(#"<w:ind w:left="0" w:firstLine="720"/>"#))
        check("docx: title page and reference list start new pages, page number in the header",
              wdoc.components(separatedBy: "<w:pageBreakBefore/>").count == 3 && (Zip.entry("word/header1.xml", in: wdata).flatMap { String(data: $0, encoding: .utf8) }?.contains(" PAGE ") ?? false))
        check("docx: the same paper gives the same file", WordWriter.docx(wtext, refs: ["lee2020": wref]).data == wdata)
        // moving, never overwriting, and back
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("passage-organize-\(getpid())")
        try? FileManager.default.removeItem(at: tmp)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("Memory"), withIntermediateDirectories: true)
        for f in ["a.pdf", "b.pdf", "Memory/a.pdf"] { try "x-\(f)".write(to: tmp.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        func item(_ id: Int, _ file: String, _ cur: String, _ folder: String) -> OrganizeItem {
            OrganizeItem(id: id, path: tmp.appendingPathComponent(file).path, title: file, authors: "", year: "", snippet: "", current: cur, folder: folder)
        }
        let r = Organizer.moveFiles([item(1, "a.pdf", "", "Memory"), item(2, "b.pdf", "", "Methods"), item(3, "b.pdf", "", "../evil")], root: tmp)
        check("two files moved", r.moves.count == 2 && r.failed == 1)
        check("a name that is taken gets a number", FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Memory/a 2.pdf").path)
              && (try? String(contentsOfFile: tmp.appendingPathComponent("Memory/a.pdf").path, encoding: .utf8)) == "x-Memory/a.pdf")
        check("a folder outside the source is refused", !FileManager.default.fileExists(atPath: tmp.deletingLastPathComponent().appendingPathComponent("evil").path))
        check("only the new folder is recorded as created", r.created == [tmp.appendingPathComponent("Methods").path])
        let back = Organizer.putBack(OrganizeLog(date: Date(), root: tmp.path, moves: r.moves, created: r.created))
        check("put back", back.count == 2 && FileManager.default.fileExists(atPath: tmp.appendingPathComponent("a.pdf").path)
              && FileManager.default.fileExists(atPath: tmp.appendingPathComponent("b.pdf").path)
              && !FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Methods").path)
              && FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Memory/a.pdf").path))
        // a source folder reached through a link such as /tmp: the second file into a folder that exists now must move too
        let tmp2 = URL(fileURLWithPath: "/private/tmp/passage-organize2-\(getpid())")
        try? FileManager.default.removeItem(at: tmp2)
        try FileManager.default.createDirectory(at: tmp2, withIntermediateDirectories: true)
        for f in ["p.pdf", "q.pdf"] { try "x".write(to: tmp2.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        let r2 = Organizer.moveFiles(["p.pdf", "q.pdf"].enumerated().map {
            OrganizeItem(id: $0.offset, path: tmp2.appendingPathComponent($0.element).path, title: $0.element, authors: "", year: "", snippet: "", current: "", folder: "Topic")
        }, root: tmp2)
        check("two files into one new folder", r2.moves.count == 2 && r2.failed == 0)
        try? FileManager.default.removeItem(at: tmp2)
        // the index follows a moved file
        let dbFile = tmp.appendingPathComponent("t.sqlite").path
        let st = try Store(path: dbFile)
        try st.write(doc: DocMeta(source: "folder", path: "/x/a.pdf", key: nil, title: "A", authors: ["Doe"], year: "2020", citekey: "doe2020a", mtime: 5),
                     chunks: [Chunk(kind: "text", pageLabel: "1", pageIndex: 0, text: "hello world again", comment: nil, sentences: ["hello world again"])], vectors: [[[0.1, 0.2]]])
        try st.relocate(from: "/x/a.pdf", to: "/x/Memory/a.pdf")
        let moved = try st.listDocs().first
        check("index keeps passages under the new path", moved?.path == "/x/Memory/a.pdf" && moved?.passages == 1 && st.docMtime(path: "/x/Memory/a.pdf") == 5 && st.docMtime(path: "/x/a.pdf") == nil)
        try? FileManager.default.removeItem(at: tmp)
        // Check: where a finding points
        let draft = "---\ntitle: T\n---\n\nA \u{201C}answered eighty one percent correctly\u{201D} [@smith2020jurors, p. 1] and [@smith2020jurors2]."
        let items = Checker.run(text: draft, refs: [:], passagesFor: { _ in nil })
        check("unknown citation points at its key", items.contains { $0.title.hasPrefix("Unknown citation @smith2020jurors") && $0.anchor == "@smith2020jurors" })
        let places = Drafts.occurrences(of: "@smith2020jurors", in: draft)
        check("a key does not match the start of a longer key", places.count == 1)
        check("a quote points at its own text", Checker.quotes(in: draft).first.map { Drafts.occurrences(of: $0.anchor, in: draft).count == 1 } == true)
        // importing a paper: citations, title page, structure
        func ref(_ key: String, _ family: String, _ year: String, _ title: String) -> RefMeta {
            RefMeta(key: key, authors: [.init(family: family)], year: year, title: title, source: "index")
        }
        let refs = [ref("ortega2023confidence", "Ortega", "2023", "Confidence"), ref("ortega2023lineup", "Ortega", "2023", "Lineup"), ref("nakamura2020x", "Nakamura", "2020", "X")]
        let idx = DraftImport.CiteIndex(refs: Dictionary(uniqueKeysWithValues: refs.map { ($0.key, $0) }))
        var found = 0, linked = 0
        func link(_ s: String) -> String { DraftImport.link(s, index: idx, found: &found, linked: &linked) }
        check("import: (Author, Year, p.)", link("as shown (Nakamura, 2020, p. 4).") == "as shown [@nakamura2020x, p. 4].")
        check("import: Author (Year)", link("Nakamura (2020) found it.") == "@nakamura2020x found it.")
        check("import: Author et al. (Year, p.)", link("Nakamura et al. (2020, p. 4) found it.") == "@nakamura2020x [p. 4] found it.")
        check("import: two works in one pair of brackets", link("(Nakamura, 2020; Ortega et al., 2023b)") == "[@nakamura2020x; @ortega2023lineup]")
        check("import: same author and year without a letter is left alone", link("(Ortega et al., 2023)") == "(Ortega et al., 2023)")
        check("import: unknown work and prefixed citation are left alone", link("(Smith, 1999) and (e.g., Nakamura, 2020)") == "(Smith, 1999) and (e.g., Nakamura, 2020)")
        check("import: a bracket that is not a citation is left alone", link("(see Figure 2 in 2020)") == "(see Figure 2 in 2020)")
        let paras: [DraftImport.Para] = ["Title of the Paper", "Jordyn Test", "Department of Psychology, ASU", "PSY 710: Forensic Psychology", "Dr. Example", "5 December 2026"].map { var p = DraftImport.Para(); p.plain = $0; p.marked = $0; return p }
        let tp = DraftImport.titlePage(paras)
        check("import: title page fields", tp.fields["title"] == "Title of the Paper" && tp.fields["author"] == "Jordyn Test" && tp.fields["affiliation"] == "Department of Psychology, ASU"
              && tp.fields["course"] == "PSY 710: Forensic Psychology" && tp.fields["instructor"] == "Dr. Example" && tp.fields["date"] == "5 December 2026" && tp.consumed == 6)
        print("\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)

    case "organize":   // passage organize DIR --db index.sqlite --provider codex|claudeCode|... [--ai-model m] [--apply]: proposal, or the move on a copy
        guard args.count >= 1, let p = AIProvider(rawValue: option("--provider") ?? "") else { fail("usage: passage organize DIR --db index.sqlite --provider codex|claudeCode|... [--ai-model m] [--apply]") }
        let apply = flag("--apply")
        let root = URL(fileURLWithPath: (args[0] as NSString).expandingTildeInPath).path   // not standardized: /private/tmp must stay /private/tmp
        let store = try Store(path: dbPath)
        let docs = try store.listDocs().filter { $0.source == "folder" && $0.path.hasPrefix(root + "/") }
        let client = AIClient(provider: p, model: option("--ai-model") ?? p.suggestedModel)
        let sem = DispatchSemaphore(value: 0)
        Task {
            do {
                let built = Organizer.gather(docs, rootPath: root, indexPath: dbPath)
                let result = try await Organizer.ask(built, client: client) { print($0) }
                for f in Set(result.map(\.folder)).sorted() {
                    print("\n[\(f.isEmpty ? "stays" : f)]")
                    for i in result where i.folder == f { print("   \(i.title)  (\(i.fileName))") }
                }
                if apply {
                    let r = Organizer.moveFiles(result, root: URL(fileURLWithPath: root))
                    for m in r.moves { try store.relocate(from: m.from, to: m.to) }
                    print("\nmoved \(r.moves.count), failed \(r.failed), folders created \(r.created.count)")
                }
            } catch { print("error: \(error)") }
            sem.signal()
        }
        sem.wait()

    case "ask":   // passage ask "question" --provider claudeCode|codex|anthropic|openai [--model m]
        guard args.count >= 1, let p = AIProvider(rawValue: option("--provider") ?? "") else { fail("usage: passage ask \"question\" --provider apple|ollama|lmstudio|codex|claudeCode|openai|anthropic|deepseek|openrouter|gemini|groq|mistral") }
        let store = try Store(path: dbPath)
        let searcher = Searcher(store: store, embedder: try embedder(for: store, indexing: false))
        let hits = try searcher.search(args[0], mode: "hybrid", limit: 8)
        let block = hits.enumerated().map { i, h in
            "[\(i + 1)] \(h.title), \(Citation.format("apa", citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel, title: h.title))\n\(h.text)"
        }.joined(separator: "\n\n")
        let client = AIClient(provider: p, model: option("--ai-model") ?? p.suggestedModel)
        let first = hits.enumerated().map { i, h in AskSource(n: i + 1, title: h.title, citation: "", text: h.text, path: h.path, pageIndex: h.pageIndex) }
        let more = AskMore(first: first) { q, limit in
            ((try? searcher.search(q, mode: "hybrid", limit: limit)) ?? []).map { h in
                AskSource(n: 0, title: h.title, citation: Citation.format("apa", citekey: h.citekey, authors: h.authors, year: h.year, page: h.pageLabel, title: h.title),
                          text: h.text, path: h.path, pageIndex: h.pageIndex)
            }
        }
        let sem = DispatchSemaphore(value: 0)
        Task {
            let prompt = "Passages:\n\n\(block)\n\nQuestion: \(args[0])"
            do {
                print(p == .apple ? try await client.appleAnswer(system: Assistant.system, prompt: prompt, more: more)
                                  : try await client.complete(system: Assistant.system, prompt: prompt))
                for s in more.found { print("\n[\(s.n)] found by the search tool: \(s.title), \(s.citation)") }
            }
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
