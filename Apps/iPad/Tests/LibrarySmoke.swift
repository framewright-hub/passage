import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

// Runs the iPad app's library model on this Mac: index the sample library, search, copy.
// Built and run by scripts/check-ipad.sh --run; compares with spec/golden/expected.json.
@main
struct LibrarySmoke {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        guard args.count == 3 else { print("usage: LibrarySmoke SAMPLE_LIBRARY_DIR SUPPORT_DIR"); exit(2) }
        let sample = URL(fileURLWithPath: args[1]), support = URL(fileURLWithPath: args[2])
        let lib = MobileLibrary(supportDir: support)
        lib.choose([.pdfs: sample.appendingPathComponent("Papers"), .notes: sample.appendingPathComponent("Notes")])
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

        // Integrations: references from the sample .bib, a literature note, the Shortcuts quick search.
        lib.choose([.bib: sample.appendingPathComponent("Papers/sample.bib")])
        while lib.indexing != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        let ortega = lib.docs.first { $0.citekey == "ortega2023confidence" }!
        let entry = lib.referenceEntry(ortega)?.map(\.0).joined() ?? ""
        print("reference: \(entry.prefix(120))")
        let vault = support.appendingPathComponent("vault")
        try! FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        lib.chooseVault(vault)
        let first = await lib.writeLiteratureNote(ortega), second = await lib.writeLiteratureNote(ortega)
        let note = (try? String(contentsOf: vault.appendingPathComponent("ortega2023confidence.md"), encoding: .utf8)) ?? ""
        print("note: \(MobileLibrary.message(first)) / \(MobileLibrary.message(second))")
        let noteOK = note.contains("citekey: \"ortega2023confidence\"") && note.contains("91 percent") && note.contains("passage://open")
            && { if case .unchanged = second { return true } else { return false } }()
        // Reading plan: the sample's plan, a due date, the overdue count, the matrix as CSV, status in the note.
        lib.study.seedSample(from: sample.appendingPathComponent("study.json"))
        let seeded = lib.study.entry("ortega2023lineup")
        let late = lib.study.overdueCount
        lib.study.setDue("chen2019instructions", Calendar.current.date(byAdding: .day, value: -3, to: Date()), title: "Chen")
        lib.study.setField("chen2019instructions", \.findings, "Jurors misread the standard instruction.")
        let reread = MobileStudy(supportDir: support).entry("chen2019instructions")
        let csv = StudyBook.csv(lib.docs.filter { !$0.isNote }.map { (MobileLibrary.citation($0), $0.title, $0.year ?? "", lib.study.entry($0.citekey)) })
        _ = await lib.writeLiteratureNote(ortega)
        let note2 = (try? String(contentsOf: vault.appendingPathComponent("ortega2023confidence.md"), encoding: .utf8)) ?? ""
        let plan = seeded.status == "reading" && seeded.due.map { StudyBook.daysLeft($0) } == 2 && late == 1
            && lib.study.overdueCount == 2 && reread.findings.hasPrefix("Jurors") && StudyBook.dueText(reread.due!) == "3 days late"
            && csv.contains("Jurors misread") && note2.contains("reading-status: \"done\"")
        print("plan: seeded \(seeded.status) due in \(seeded.due.map { StudyBook.daysLeft($0) } ?? -99) days, overdue \(late) then \(lib.study.overdueCount), \(StudyBook.dueText(reread.due!)), csv rows \(csv.split(separator: "\n").count), note status \(note2.contains("reading-status")) -> \(plan)")

        let quick = MobileLibrary.quickSearch("are confident witnesses usually right", supportDir: support)
        print("quick search: \(quick?.citekey ?? "nothing") p \(quick?.pageLabel ?? "-")")
        let integrations = entry.contains("Ortega") && entry.contains("2023") && noteOK && quick?.citekey == "ortega2023confidence"
        print("integrations: \(integrations)")

        // The folder moves, as the app's container does on iPadOS after an update: nothing is read again.
        let docsBefore = lib.counts.docs
        let movedTo = sample.deletingLastPathComponent().appendingPathComponent("moved").appendingPathComponent(sample.lastPathComponent)
        try! FileManager.default.createDirectory(at: movedTo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! FileManager.default.moveItem(at: sample, to: movedTo)
        let again = MobileLibrary(supportDir: support)
        again.choose([.pdfs: movedTo.appendingPathComponent("Papers"), .notes: movedTo.appendingPathComponent("Notes")])
        while again.indexing != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        let st = again.lastStats
        let hit = (await again.search("are confident witnesses usually right", filter: "all") ?? []).first
        let followed = st?.new == 0 && st?.removed == 0 && again.lastMoved == Int(docsBefore)
            && again.counts.docs == docsBefore && (hit?.path.hasPrefix(MobileLibrary.canonicalPath(movedTo)) ?? false)
            && FileManager.default.fileExists(atPath: hit?.path ?? "")
        print("moved folder: \(again.lastMoved) documents followed, \(st?.new ?? -1) read again, \(st?.skipped ?? -1) unchanged, \(st?.removed ?? -1) removed, result opens: \(followed)")

        // Drafts: the sample drafts, Check as the command line prints it (golden), the APA PDF, LaTeX for Overleaf.
        let drafts = again.drafts
        drafts.seedSample(from: movedTo.appendingPathComponent("Drafts"))
        let wantCheck = golden["check"] as! [String: [String]]
        var checkSame = 0
        for item in drafts.items {
            drafts.selected = item.url
            drafts.check()
            while drafts.checking { try? await Task.sleep(nanoseconds: 50_000_000) }
            let got = drafts.checkItems.map(DraftText.line)
            let name = item.url.deletingPathExtension().lastPathComponent
            if got == wantCheck[name] { checkSame += 1 } else { print("DIFF check \(name):\n" + got.joined(separator: "\n")) }
        }
        drafts.selected = drafts.items.first { $0.title.contains("procedure") || $0.url.lastPathComponent.contains("procedure") }?.url
        drafts.renderNow()
        let pages = drafts.pdf.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGPDFDocument($0) }?.numberOfPages ?? 0
        drafts.previewOpen = true
        let previewPages = drafts.pages.count
        let zip = drafts.exportLaTeX()
        let zipSize = zip.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        let draftCount = drafts.items.count
        drafts.newDraft()
        let created = drafts.items.count == draftCount + 1 && drafts.target == 5000 && drafts.daysLeft == 30
        if let u = drafts.selected { drafts.delete(u) }
        let quote = DraftText.quote((await again.search("confidence and accuracy of eyewitnesses", filter: "papers") ?? [])[0])
        let draftsOK = checkSame == wantCheck.count && pages >= 3 && previewPages == pages && drafts.problems.isEmpty && zipSize > 500 && created
            && drafts.items.count == draftCount && quote.contains("[@")
        print("drafts: check \(checkSame)/\(wantCheck.count) same as golden, PDF \(pages) pages, preview \(previewPages) pages, LaTeX zip \(zipSize) bytes, new draft \(created), quote \(quote.suffix(40)) -> \(draftsOK)")

        // Reminders and Calendar: what would go there (no EventKit here, so nobody's reminders are touched).
        let want = MobileTasks.desired(entries: again.study.entries, docs: again.docs, drafts: drafts.items)
        let planned = again.study.entries.filter { $0.value.due != nil && $0.value.status != "done" }.count
        let firstItem = want.reading.first
        let fresh = TaskSync.plan(desired: want.reading + want.drafts, links: [:], remote: [:], readKeys: want.readKeys, completable: true)
        let tasksOK = want.reading.count == planned && want.reading.allSatisfy { $0.title.hasPrefix("Read: ") }
            && firstItem?.url == firstItem.map { PassageLink.open(key: String($0.id.dropFirst(5))) }
            && want.drafts.count == drafts.items.count && want.drafts.allSatisfy { $0.title.hasPrefix("Hand in: ") && $0.notes.hasPrefix(TaskSync.draftNote) }
            && fresh.count == want.reading.count + want.drafts.count
        print("tasks: \(want.reading.count) reading reminders of \(planned) planned, \(want.drafts.count) draft deadlines, \(want.readKeys.count) read, first \(firstItem?.title.prefix(40) ?? "-") -> \(tasksOK)")

        // AI helper: what would be sent and how answers are read (no network, no keys, nobody's Keychain touched).
        let paper = again.docs.first { $0.citekey == "ortega2023confidence" }!
        let all = await again.withStore { try $0.passages(docID: paper.id) } ?? []
        let chosen = AIPrompts.matrixPassages(all)
        let matrixPrompt = AIPrompts.matrixPrompt(title: paper.title, passages: chosen)
        let row = AIPrompts.parseMatrix("Here it is: {\"sample\": \"412 witnesses [1]\", \"method\": \"field study [2]\", \"findings\": \"high confidence was accurate [3]\"} Done.")
        let askHits = Array((await again.search("are confident witnesses usually right", filter: "all") ?? []).prefix(AIPrompts.askLimit(onDevice: false)))
        let sources = askHits.enumerated().map { i, h in AskSource(n: i + 1, title: h.title, citation: MobileLibrary.citation(h), text: h.text, path: h.path, pageIndex: h.pageIndex) }
        let askPrompt = AIPrompts.askPrompt(question: "Are confident witnesses usually right?", sources: sources)
        let aiOK = !chosen.isEmpty && chosen.count <= 14 && chosen.allSatisfy { $0.kind == "text" } && matrixPrompt.contains("[1] (page ")
            && row.count == 3 && AIPrompts.cited(in: "Yes [2], mostly [1][2].") == [2, 1]
            && sources.count == 8 && askPrompt.hasPrefix("Passages:") && askPrompt.contains("[8] ") && askPrompt.hasSuffix("Question: Are confident witnesses usually right?")
            && !AIProvider.available.isEmpty
        print("ai: matrix \(chosen.count) of \(all.count) passages, \(row.count) fields read, ask \(sources.count) sources, prompt \(askPrompt.count) characters -> \(aiOK)")
        // Word notes: Passage's own reader (what the iPad uses) gives the same paragraphs as macOS's text system.
        func paras(_ s: String?) -> [String] {
            (s ?? "").components(separatedBy: .newlines).map(Extract.clean).filter { !$0.isEmpty }
        }
        func system(_ url: URL) -> String? { try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string }
        var wordFiles = (try? FileManager.default.contentsOfDirectory(at: movedTo.appendingPathComponent("Notes"),
                                                                     includingPropertiesForKeys: nil)) ?? []
        wordFiles = wordFiles.filter { $0.pathExtension == "docx" }
        let made = support.appendingPathComponent("word-check")
        try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        let sampleText = "Méthode et résultats\nParticipants\t(n = 48) were recruited · 24 per group.\n\n"
            + String(repeating: "A long paragraph about lineup confidence and jury instructions. ", count: 30)
            + "\nZażółć gęślą jaźń: 証言の信頼性\nLast line."
        for (ext, type) in [("docx", NSAttributedString.DocumentType.officeOpenXML), ("odt", .openDocument)] {
            let a = NSAttributedString(string: sampleText)
            do {
                let d = try a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: type])
                let u = made.appendingPathComponent("made.\(ext)"); try d.write(to: u); wordFiles.append(u)
            } catch { print("word: could not make the .\(ext) test file: \(error)") }
        }
        var wordSame = 0
        for f in wordFiles {
            let mine = paras(WordReader.text(at: f)), theirs = paras(system(f))
            if !mine.isEmpty && mine == theirs { wordSame += 1 }
            else { print("word differs: \(f.lastPathComponent) own \(mine.count) paragraphs, system \(theirs.count)") }
        }
        let junk = made.appendingPathComponent("junk.docx")
        try? Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 7919) }).write(to: junk)
        let firstDocx = wordFiles.first { $0.pathExtension == "docx" }
        let cut = made.appendingPathComponent("cut.docx")
        if let f = firstDocx, let d = try? Data(contentsOf: f) { try? d.prefix(d.count / 2).write(to: cut) }
        let rejects = WordReader.text(at: junk) == nil && WordReader.text(at: cut) == nil
        let wordOK = wordFiles.count == 4 && wordSame == wordFiles.count && rejects
        print("word: \(wordSame) of \(wordFiles.count) files the same as the system reader (2 sample .docx, made .docx and .odt), broken files refused \(rejects) -> \(wordOK)")

        exit(same == queries.count && recorded && integrations && plan && followed && draftsOK && tasksOK && aiOK && wordOK ? 0 : 1)
    }
}
