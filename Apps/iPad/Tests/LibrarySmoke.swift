import Foundation

// Runs the iPad app's library model on this Mac: index the sample library, search, copy.
// Built and run by scripts/check-ipad.sh --run; compares with spec/golden/expected.json.
@main
struct LibrarySmoke {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        guard args.count == 3 else { print("usage: LibrarySmoke SAMPLE_LIBRARY_DIR SUPPORT_DIR"); exit(2) }
        let sample = URL(fileURLWithPath: args[1]), support = URL(fileURLWithPath: args[2])
        let lib = MobileLibrary(supportDir: support)
        lib.choose(.pdfs, url: sample.appendingPathComponent("Papers"))
        lib.choose(.notes, url: sample.appendingPathComponent("Notes"))
        while lib.indexing != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        if let p = lib.problem { print("FAIL index: \(p)"); exit(1) }
        print("indexed \(lib.counts.docs) documents, \(lib.counts.chunks) passages: \(lib.status)")

        let golden = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "spec/golden/expected.json"))) as! [String: Any]
        let queries = golden["search"] as! [[String: Any]]
        var same = 0
        for q in queries {
            let query = q["query"] as! String
            let want = (q["top"] as! [[String: Any]]).first!
            let hits = await lib.search(query, filter: "all") ?? []
            let got = hits.first
            // a note is cited as "your note" in the apps and "[your note]" by the command line (spec/citations.md)
            let citationMatches = got.map { MobileLibrary.isNote($0) || MobileLibrary.citation($0) == want["citation"] as? String } ?? false
            if got?.citekey == want["citekey"] as? String && got?.pageLabel == want["page"] as? String && citationMatches { same += 1 }
            else { print("DIFF \(query): \(got?.citekey ?? "nothing") p \(got?.pageLabel ?? "-")") }
        }
        print("golden best passage: \(same)/\(queries.count)")

        let hits = await lib.search("are confident witnesses usually right", filter: "all") ?? []
        let before = lib.copied.count
        let msg = lib.copy(hits[0], mode: .quote)
        print("\(msg): \(MobileLibrary.text(hits[0], mode: .quote).prefix(90))…")
        print("citation: \(MobileLibrary.text(hits[0], mode: .citation)) | narrative: \(MobileLibrary.text(hits[0], mode: .narrative))")
        let papers = await lib.search("confident witnesses", filter: "notes") ?? []
        print("notes filter: \(papers.count) results, all notes: \(papers.allSatisfy { MobileLibrary.isNote($0) })")
        let recorded = lib.copied.count == min(before + 1, 200)
        print("recorded in Copied: \(recorded)")
        exit(same == queries.count && recorded ? 0 : 1)
    }
}
