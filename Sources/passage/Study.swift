import SwiftUI
import AppKit
import UserNotifications

/// What the student records about one paper: reading status and due date, and its row in the literature matrix.
struct StudyEntry: Codable, Hashable {
    var status: String = "none"          // none, toRead, reading, done
    var due: Date?
    var sample = ""
    var method = ""
    var findings = ""
    var notes = ""
    var aiFilled = false                 // true until the student edits the row
}

final class Study: ObservableObject {
    static let shared = Study()
    @Published var entries: [String: StudyEntry] = [:] { didSet { save() } }
    @Published var selected: String?                     // citekey
    @Published var filling: Set<String> = []
    @Published var status = ""

    private var url: URL { Library.shared.supportDir.appendingPathComponent("study.json") }

    private init() {
        if let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([String: StudyEntry].self, from: d) { entries = e }
    }
    private func save() { if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url, options: .atomic) } }

    func entry(_ key: String) -> StudyEntry { entries[key] ?? StudyEntry() }
    func binding(_ key: String, _ path: WritableKeyPath<StudyEntry, String>) -> Binding<String> {
        Binding(get: { self.entry(key)[keyPath: path] },
                set: { var e = self.entry(key); e[keyPath: path] = $0; e.aiFilled = false; self.entries[key] = e })
    }

    // MARK: reading list

    func setStatus(_ key: String, _ s: String) { var e = entry(key); e.status = s; if s == "done" { e.due = nil }; entries[key] = e; schedule(key) }
    func setDue(_ key: String, _ d: Date?) {
        var e = entry(key); e.due = d; if d != nil && e.status == "none" { e.status = "toRead" }; entries[key] = e; schedule(key)
    }

    /// Every reading notification again, after Reminders was switched on or off.
    func rescheduleAll() { for key in entries.keys { schedule(key) } }

    /// A reminder at 9:00 on the due day. Asks for permission the first time. With Apple Reminders switched on,
    /// the reminder there alerts instead, so Passage sends none of its own.
    func schedule(_ key: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        let id = "read-\(key)"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        if CalendarSync.shared.remindersOn { return }
        let e = entry(key)
        guard let due = e.due, e.status != "done" else { return }
        let title = Library.shared.docs.first { $0.citekey == key }?.title ?? key
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent()
            c.title = "Reading due today"
            c.body = title
            var when = Calendar.current.dateComponents([.year, .month, .day], from: due)
            when.hour = 9
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }

    var overdueCount: Int {
        let today = Calendar.current.startOfDay(for: Date())
        return entries.values.filter { $0.status != "done" && ($0.due.map { $0 < today } ?? false) }.count
    }

    // MARK: matrix filled by AI

    static let system = """
    You fill one row of a literature review matrix for a PhD student. You get numbered passages from one paper. \
    Reply with JSON only: {"sample": "...", "method": "...", "findings": "..."}. Each value at most 35 words, \
    taken only from the passages, ending with the passage numbers used, like [2][5]. sample: who and how many \
    (participants, cases, documents or data set). method: design and measures. findings: main results. \
    If a value is not in the passages, write "Not reported in the indexed text".
    """

    /// The JSON object in a text answer, as sample, method and findings; empty when there is none.
    static func parseRow(_ raw: String) -> [String: String] {
        let json = raw.firstIndex(of: "{").flatMap { a in raw.lastIndex(of: "}").map { String(raw[a...$0]) } } ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: String] ?? [:]
    }

    /// Picks the passages most likely to describe sample, method and results, sends them, stores the answer.
    func fill(_ doc: DocRow) {
        let key = doc.citekey
        guard !filling.contains(key) else { return }
        let ai = Assistant.shared
        guard ai.provider != .off else { status = "Turn on the AI helper in Settings first."; return }
        guard ai.ensureConsent() else { status = "Not sent: permission was not given."; return }
        filling.insert(key); status = "Reading \(doc.title)…"
        let path = Library.shared.indexPath, client = ai.client
        DispatchQueue.global(qos: .userInitiated).async {
            let passages = ((try? Store(path: path).passages(docID: doc.id)) ?? []).filter { $0.kind == "text" }
            let cues = ["participant", "sample", "n =", "recruited", "respondents", "data set", "dataset", "corpus",
                        "method", "design", "procedure", "measure", "we used", "experiment",
                        "result", "found", "significant", "show that", "we find", "conclude"]
            func score(_ t: String) -> Int { let l = t.lowercased(); return cues.filter { l.contains($0) }.count }
            var chosen = Array(passages.prefix(4))
            for h in passages.dropFirst(4).sorted(by: { score($0.text) > score($1.text) }).prefix(10) { chosen.append(h) }
            let block = chosen.enumerated().map { "[\($0 + 1)] (page \($1.pageLabel ?? "?")) \($1.text)" }.joined(separator: "\n\n")
            Task {
                do {
                    let prompt = "Paper: \(doc.title)\n\nPassages:\n\n\(block)"
                    let o: [String: String]
                    if let typed = try await client.appleMatrixRow(system: Self.system, prompt: prompt) { o = typed }
                    else { o = Self.parseRow(try await client.complete(system: Self.system, prompt: prompt)) }
                    await MainActor.run {
                        var e = self.entry(key)
                        if o.isEmpty { self.status = "The answer could not be read. Try again." }
                        else {
                            e.sample = o["sample"] ?? e.sample; e.method = o["method"] ?? e.method; e.findings = o["findings"] ?? e.findings
                            e.aiFilled = true; self.entries[key] = e; self.status = ""
                        }
                        self.filling.remove(key)
                    }
                } catch {
                    await MainActor.run { self.status = error.localizedDescription; self.filling.remove(key) }
                }
            }
        }
    }

    func exportCSV(docs: [DocRow]) {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["Citation,Title,Year,Sample,Method,Findings,Notes,Status"]
        for d in docs {
            let e = entry(d.citekey)
            lines.append([Library.shared.citation(d), d.title, d.year ?? "", e.sample, e.method, e.findings, e.notes, e.status].map(q).joined(separator: ","))
        }
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = "Literature matrix.csv"
        NSApp.activate()
        if p.runModal() == .OK, let dest = p.url { try? lines.joined(separator: "\n").write(to: dest, atomically: true, encoding: .utf8) }
    }
}

// MARK: - Views

struct MatrixSidebar: View {
    @ObservedObject var study: Study
    @ObservedObject var lib: Library
    var papers: [DocRow] { lib.docs.filter { !$0.isNote } }
    var filled: Int { papers.filter { !study.entry($0.citekey).findings.isEmpty }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One row per paper: who was studied, how, and what was found. Edit any cell; rows filled by AI are marked until you change them.")
                .font(.callout).foregroundStyle(.secondary)
            LabeledContent("Rows with findings", value: "\(filled) of \(papers.count)")
            Button {
                for d in papers where study.entry(d.citekey).findings.isEmpty { study.fill(d) }
            } label: { Label("Fill Empty Rows with AI", systemImage: "sparkles") }
            .disabled(Assistant.shared.provider == .off || !study.filling.isEmpty)
            if !study.filling.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("\(study.filling.count) papers in progress").font(.caption) }
            }
            if !study.status.isEmpty { Text(study.status).font(.caption).foregroundStyle(.secondary) }
            Button { study.exportCSV(docs: papers) } label: { Label("Export CSV", systemImage: "tablecells") }
            Text("CSV opens in Excel, Numbers or Google Sheets.").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
        .navigationTitle("Literature Matrix")
    }
}

struct MatrixTable: View {
    @ObservedObject var study: Study
    @ObservedObject var lib: Library
    var papers: [DocRow] { lib.docs.filter { !$0.isNote } }

    var body: some View {
        Table(papers, selection: $study.selected.mapToID(papers)) {
            TableColumn("Study") { d in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(lib.citation(d)).font(.callout.weight(.medium))
                        if study.entry(d.citekey).aiFilled { Image(systemName: "sparkles").foregroundStyle(.purple).help("Filled by AI, not yet checked") }
                    }
                    Text(d.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }.width(min: 160, ideal: 200)
            TableColumn("Sample") { d in cell(d, \.sample) }.width(min: 120, ideal: 170)
            TableColumn("Method") { d in cell(d, \.method) }.width(min: 120, ideal: 170)
            TableColumn("Findings") { d in cell(d, \.findings) }.width(min: 150, ideal: 230)
            TableColumn("Notes") { d in cell(d, \.notes) }.width(min: 100, ideal: 150)
            TableColumn("") { d in
                if study.filling.contains(d.citekey) { ProgressView().controlSize(.small) }
                else {
                    Button { study.fill(d) } label: { Image(systemName: "sparkles") }
                        .buttonStyle(.borderless).help("Fill this row with AI from the paper's passages")
                        .disabled(Assistant.shared.provider == .off)
                }
            }.width(28)
        }
    }

    func cell(_ d: DocRow, _ path: WritableKeyPath<StudyEntry, String>) -> some View {
        TextField("", text: study.binding(d.citekey, path), axis: .vertical)
            .textFieldStyle(.plain).font(.callout).lineLimit(1...6)
    }
}

extension Binding where Value == String? {
    /// Table selection works on row ids; the matrix keeps citation keys.
    func mapToID(_ docs: [DocRow]) -> Binding<DocRow.ID?> {
        Binding<DocRow.ID?>(get: { docs.first { $0.citekey == self.wrappedValue }?.id },
                            set: { id in self.wrappedValue = docs.first { $0.id == id }?.citekey })
    }
}

struct ReadingList: View {
    @ObservedObject var study: Study
    @ObservedObject var lib: Library

    func group(_ title: String, _ docs: [DocRow]) -> some View {
        SwiftUI.Section(title) {
            ForEach(docs) { d in
                let e = study.entry(d.citekey)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title).lineLimit(2)
                    HStack {
                        Text(d.byline).lineLimit(1)
                        Spacer()
                        if let due = e.due { Text(due.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(due < Calendar.current.startOfDay(for: Date()) ? Appearance.shared.danger : .secondary) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(d.citekey)
            }
        }
    }

    var body: some View {
        let papers = lib.docs.filter { !$0.isNote }
        let today = Calendar.current.startOfDay(for: Date())
        let byDue: (DocRow, DocRow) -> Bool = { (study.entry($0.citekey).due ?? .distantFuture) < (study.entry($1.citekey).due ?? .distantFuture) }
        let overdue = papers.filter { let e = study.entry($0.citekey); return e.status != "done" && (e.due.map { $0 < today } ?? false) }.sorted(by: byDue)
        let toRead = papers.filter { let e = study.entry($0.citekey); return e.status == "toRead" && !overdue.contains($0) }.sorted(by: byDue)
        let reading = papers.filter { let e = study.entry($0.citekey); return e.status == "reading" && !overdue.contains($0) }.sorted(by: byDue)
        let done = papers.filter { study.entry($0.citekey).status == "done" }
        let other = papers.filter { study.entry($0.citekey).status == "none" && !overdue.contains($0) }
        List(selection: $study.selected) {
            if !overdue.isEmpty { group("Overdue", overdue) }
            if !reading.isEmpty { group("Reading", reading) }
            if !toRead.isEmpty { group("To Read", toRead) }
            if !other.isEmpty { group("Not Planned", other) }
            if !done.isEmpty { group("Done", done) }
        }
        .navigationTitle("Reading List")
    }
}

struct ReadingDetail: View {
    @ObservedObject var study: Study
    @ObservedObject var lib: Library

    var body: some View {
        if let key = study.selected, let d = lib.docs.first(where: { $0.citekey == key }) {
            let e = study.entry(key)
            Form {
                SwiftUI.Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(d.title).font(.title3.weight(.semibold))
                        Text(lib.citation(d)).foregroundStyle(.secondary)
                    }
                    Picker("Status", selection: Binding(get: { e.status }, set: { study.setStatus(key, $0) })) {
                        Text("Not planned").tag("none"); Text("To read").tag("toRead"); Text("Reading").tag("reading"); Text("Done").tag("done")
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        if let due = e.due {
                            DatePicker("Read by", selection: Binding(get: { due }, set: { study.setDue(key, $0) }), displayedComponents: .date)
                            Button("Clear") { study.setDue(key, nil) }
                        } else {
                            Text("No due date").foregroundStyle(.secondary)
                            Spacer()
                            Button("Tomorrow") { study.setDue(key, Calendar.current.date(byAdding: .day, value: 1, to: Date())) }
                            Button("In a Week") { study.setDue(key, Calendar.current.date(byAdding: .day, value: 7, to: Date())) }
                        }
                    }
                    Text("A reminder appears at 9:00 on the due day.").font(.caption).foregroundStyle(.secondary)
                }
                SwiftUI.Section {
                    TextField("Sample", text: study.binding(key, \.sample), axis: .vertical)
                    TextField("Method", text: study.binding(key, \.method), axis: .vertical)
                    TextField("Findings", text: study.binding(key, \.findings), axis: .vertical)
                    TextField("Notes", text: study.binding(key, \.notes), axis: .vertical)
                    HStack {
                        Button { study.fill(d) } label: { Label("Fill with AI", systemImage: "sparkles") }
                            .disabled(Assistant.shared.provider == .off || study.filling.contains(key))
                        if study.filling.contains(key) { ProgressView().controlSize(.small) }
                        if e.aiFilled { Text("Filled by AI: check against the paper").font(.caption).foregroundStyle(.purple) }
                        Spacer()
                        Button("Open PDF") { NSWorkspace.shared.open(URL(fileURLWithPath: d.path)) }
                    }
                } header: { Text("Literature matrix") }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("Plan your reading", systemImage: "books.vertical",
                                   description: Text("Pick a paper, set when you want to have read it, and Passage reminds you on the day."))
        }
    }
}

/// The matrix controls in one bar above the full-width table.
struct MatrixHeader: View {
    @ObservedObject var study: Study
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    var papers: [DocRow] { lib.docs.filter { !$0.isNote } }
    var filled: Int { papers.filter { !study.entry($0.citekey).findings.isEmpty }.count }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Literature Matrix").font(look.ui(15, .semibold))
                Text("\(filled) of \(papers.count) papers have findings. Edit any cell; AI rows are marked until you change them.")
                    .font(look.ui(12)).foregroundStyle(.secondary)
            }
            Spacer()
            if !study.filling.isEmpty {
                ProgressView().controlSize(.small)
                Text("\(study.filling.count) in progress").font(look.ui(12)).foregroundStyle(.secondary)
            }
            if !study.status.isEmpty { Text(study.status).font(look.ui(12)).foregroundStyle(.secondary).lineLimit(1) }
            Button {
                for d in papers where study.entry(d.citekey).findings.isEmpty { study.fill(d) }
            } label: { Label("Fill Empty Rows with AI", systemImage: "sparkles") }
            .disabled(Assistant.shared.provider == .off || !study.filling.isEmpty)
            Button { study.exportCSV(docs: papers) } label: { Label("Export CSV", systemImage: "tablecells") }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}
