import SwiftUI

// Dashboard, Reading List and Literature Matrix on the iPad: the Mac's reading plan, in the middle column,
// with the chosen paper in the detail column.

/// Status and due date of a paper, shown in its detail view.
struct StudyCard: View {
    let doc: DocRow
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let e = study.entry(doc.citekey)
        VStack(alignment: .leading, spacing: 10) {
            Picker("Reading status", selection: Binding(get: { e.status }, set: { study.setStatus(doc.citekey, $0) })) {
                ForEach(StudyBook.statuses, id: \.id) { Text($0.name).tag($0.id) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 10) {
                Toggle("Due date", isOn: Binding(get: { e.due != nil }, set: { on in
                    study.setDue(doc.citekey, on ? Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) : nil,
                                 title: doc.title)
                }))
                .fixedSize()
                .disabled(e.status == "done")
                if let due = e.due {
                    DatePicker("Due", selection: Binding(get: { due }, set: { study.setDue(doc.citekey, $0, title: doc.title) }),
                               displayedComponents: .date)
                        .labelsHidden()
                    Text(StudyBook.dueText(due)).font(.footnote)
                        .foregroundStyle(StudyBook.isOverdue(e) ? Color.red : Theme.secondaryText(scheme))
                }
                Spacer()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(look.card(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.2)))
    }
}

/// A due date as a small label: red when late.
struct DueLabel: View {
    let entry: StudyEntry
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let due = entry.due, entry.status != "done" {
            Text(StudyBook.dueText(due)).font(.caption).monospacedDigit()
                .foregroundStyle(StudyBook.isOverdue(entry) ? Color.red : Theme.secondaryText(scheme))
        }
    }
}

struct ReadingList: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let papers = library.docs.filter { !$0.isNote }
        List {
            ForEach(["reading", "toRead", "done", "none"], id: \.self) { status in
                let rows = papers.filter { study.entry($0.citekey).status == status }.sorted(by: order)
                if !rows.isEmpty {
                    SwiftUI.Section(StudyBook.statusName(status)) {
                        ForEach(rows) { d in row(d) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(look.style == nil ? .automatic : .hidden)
        .overlay { if papers.isEmpty { Text("Papers you add show up here with a status and a due date.").foregroundStyle(.secondary).padding() } }
        .navigationTitle("Reading List")
    }

    /// Due first, the soonest at the top; papers without a date after them, by title.
    private func order(_ a: DocRow, _ b: DocRow) -> Bool {
        let da = study.entry(a.citekey).due, db = study.entry(b.citekey).due
        switch (da, db) {
        case let (x?, y?): return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private func row(_ d: DocRow) -> some View {
        Button { model.choose(d) } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(d.title).font(look.ui(15, .semibold)).lineLimit(2)
                    Text(d.byline).font(look.ui(13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                DueLabel(entry: study.entry(d.citekey))
            }
            .padding(.vertical, look.rowPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(model.selectedDoc == d.id ? look.selection(scheme) : look.card(scheme))
        .accessibilityAddTraits(model.selectedDoc == d.id ? .isSelected : [])
    }
}

struct MatrixList: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let papers = library.docs.filter { !$0.isNote }
        List {
            SwiftUI.Section {
                ForEach(papers) { d in row(d) }
            } footer: {
                Text("One row per paper: sample, method and findings side by side. Export as CSV for a spreadsheet.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(look.style == nil ? .automatic : .hidden)
        .navigationTitle("Literature Matrix")
        .toolbar {
            ShareLink(item: csvFile(papers), preview: SharePreview("Literature matrix.csv")) {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func row(_ d: DocRow) -> some View {
        let e = study.entry(d.citekey)
        return Button { model.choose(d) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(d.title).font(look.ui(15, .semibold)).lineLimit(2)
                Text(d.byline).font(look.ui(13)).foregroundStyle(.secondary)
                Group {
                    if !e.findings.isEmpty { Text("Findings: " + e.findings).lineLimit(2) }
                    else if !e.method.isEmpty || !e.sample.isEmpty { Text([e.sample, e.method].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(2) }
                    else { Text("Not filled in yet").italic() }
                }
                .font(look.ui(13)).foregroundStyle(Theme.secondaryText(scheme))
            }
            .padding(.vertical, look.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(model.selectedDoc == d.id ? look.selection(scheme) : look.card(scheme))
    }

    private func csvFile(_ papers: [DocRow]) -> URL {
        let rows = papers.map { (citation: MobileLibrary.citation($0), title: $0.title, year: $0.year ?? "", entry: study.entry($0.citekey)) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Literature matrix.csv")
        try? StudyBook.csv(rows).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// One matrix row to read and edit, next to the paper.
struct MatrixDetail: View {
    let doc: DocRow
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var assistant: MobileAssistant
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(doc.title).font(look.ui(20, .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(MobileLibrary.citation(doc)).font(look.ui(15)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button { assistant.fillMatrix(doc, library: library) } label: { Label("Fill with AI", systemImage: "sparkles") }
                        .buttonStyle(.bordered)
                        .disabled(!assistant.isOn || assistant.filling.contains(doc.citekey))
                    if assistant.filling.contains(doc.citekey) { ProgressView() }
                    if !assistant.isOn {
                        Text("Turn on the AI helper in Settings.").font(.caption).foregroundStyle(.secondary)
                    } else if study.entry(doc.citekey).aiFilled {
                        Text("Proposed by the AI helper from the paper's passages; check it before you rely on it.").font(.caption).foregroundStyle(.orange)
                    }
                }
                if !assistant.status.isEmpty && !assistant.busy { Text(assistant.status).font(.caption).foregroundStyle(.secondary) }
                field("Sample", "Who and how many: participants, cases, documents or data set.", \.sample)
                field("Method", "Design and measures.", \.method)
                field("Findings", "The main results.", \.findings)
                field("Notes", "Your own notes on this paper.", \.notes)
                StudyCard(doc: doc)
            }
            .padding(20)
        }
        .navigationTitle(doc.title)
        .inlineTitle()
        .modifier(AIConsent(assistant: assistant))
    }

    private func field(_ title: String, _ hint: String, _ path: WritableKeyPath<StudyEntry, String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(hint).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: Binding(get: { study.entry(doc.citekey)[keyPath: path] },
                                     set: { study.setField(doc.citekey, path, $0) }))
                .font(look.reading(16))
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(look.readingBG(scheme)))
                .foregroundStyle(look.readingText(scheme))
                .accessibilityLabel(title)
        }
    }
}

/// The Dashboard: what is in the library, what is due, how far the matrix is, the drafts and what was copied last.
/// It has the whole width next to the sidebar; on a wide screen the cards stand in two columns, each as tall as its
/// content, and in one column when the window is narrow (Split View).
struct DashboardColumn: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var width = Box<CGFloat>(0)

    private var papers: [DocRow] { library.docs.filter { !$0.isNote } }
    private func count(_ status: String) -> Int { papers.filter { study.entry($0.citekey).status == status }.count }

    var body: some View {
        let reading = count("reading"), toRead = count("toRead")
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(Date().formatted(date: .complete, time: .omitted)).font(.subheadline).foregroundStyle(.secondary)

                if library.usingSample {
                    card {
                        Label("You are looking at the sample library", systemImage: "graduationcap").font(.headline)
                        Text("Every paper, author and number here is made up. Try a search in your own words, open a paper on its page, or give a paper a due date.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                // four tiles in a row on a full width Dashboard, two in a narrow window
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    tile("doc.text", "Papers", "\(papers.count)", "\(library.counts.chunks) passages") { model.open(.papers) }
                    tile("note.text", "Notes", "\(library.docs.count - papers.count)", "searched with your papers") { model.open(.notes) }
                    tile("highlighter", "Highlights", "\(library.docs.reduce(0) { $0 + $1.annotations })", "from your PDFs") { model.open(.highlights) }
                    tile("calendar", "To read", "\(toRead + reading)", study.overdueCount > 0 ? "\(study.overdueCount) overdue" : "on the reading list",
                         alert: study.overdueCount > 0) { model.open(.reading) }
                }

                if width.value >= 760 {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 14) { readingCard; draftsCard }
                        VStack(spacing: 14) { matrixCard; copiedCard }
                    }
                } else {
                    VStack(spacing: 14) { readingCard; matrixCard; draftsCard; copiedCard }
                }
            }
            .padding(24)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { g in
                Color.clear.onAppear { width.value = g.size.width }.onChange(of: g.size.width) { _, w in width.value = w }
            })
        }
        .navigationTitle("Dashboard")
    }

    private var readingCard: some View {
        let done = count("done"), reading = count("reading"), toRead = count("toRead")
        let due = papers.filter { let e = study.entry($0.citekey); return e.due != nil && e.status != "done" }
            .sorted { (study.entry($0.citekey).due ?? .distantFuture) < (study.entry($1.citekey).due ?? .distantFuture) }
        return card {
            HStack { Text("Reading").font(.headline); Spacer(); Button("Reading list") { model.open(.reading) }.font(.subheadline) }
            if papers.isEmpty {
                Text("Papers you add show up here with a status and a due date.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressBar(parts: [(done, look.accent), (reading, look.accent.opacity(0.6)), (toRead, look.accent.opacity(0.3))], total: papers.count)
                Text("\(done) done · \(reading) reading · \(toRead) to read · \(papers.count - done - reading - toRead) not planned")
                    .font(.caption).foregroundStyle(.secondary)
                if due.isEmpty {
                    Text("Nothing is due. Open a paper and give it a due date.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(due.prefix(5)) { d in
                    // the Dashboard has no detail column: the paper opens in the Reading List
                    Button { model.open(.reading); model.choose(d) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.title).font(look.ui(14, .semibold)).lineLimit(1)
                                Text(d.byline).font(look.ui(12)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            DueLabel(entry: study.entry(d.citekey))
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var matrixCard: some View {
        let filled = papers.filter { !study.entry($0.citekey).findings.isEmpty }.count
        let missing = papers.filter { study.entry($0.citekey).status == "done" && study.entry($0.citekey).findings.isEmpty }
        return card {
            HStack { Text("Literature matrix").font(.headline); Spacer(); Button("Matrix") { model.open(.matrix) }.font(.subheadline) }
            Text("\(filled) of \(papers.count) papers have their findings written down.").font(.callout)
            if !missing.isEmpty {
                Text("Read but not in the matrix: " + missing.prefix(3).map { $0.byline.isEmpty ? $0.title : $0.byline }.joined(separator: "; "))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var draftsCard: some View {
        card {
            HStack { Text("Drafts").font(.headline); Spacer(); Button("All") { model.open(.drafts) }.font(.subheadline) }
            if drafts.items.isEmpty {
                Text("Write a paper with citations from your library and check it before handing in.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(drafts.items.prefix(3)) { d in
                let text = (try? String(contentsOf: d.url, encoding: .utf8)) ?? ""
                let words = DraftText.wordCount(text), goal = DraftText.target(text)
                Button { model.open(.drafts); drafts.selected = d.url; model.compactColumn = .detail } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title).font(look.ui(14, .semibold)).lineLimit(1)
                            Text(goal.map { "\(words.formatted()) of \($0.formatted()) words" } ?? "\(words.formatted()) words")
                                .font(look.ui(12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let days = DraftText.daysLeft(DraftText.deadline(text)) {
                            Text(DraftText.dueText(days)).font(.caption).monospacedDigit()
                                .foregroundStyle(days < 0 ? Color.red : days <= 3 ? Color.orange : Theme.secondaryText(scheme))
                        }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var copiedCard: some View {
        card {
            HStack { Text("Copied").font(.headline); Spacer(); Button("All") { model.open(.copied) }.font(.subheadline) }
            if library.copied.isEmpty {
                Text("Passages you copy with their citation are kept here.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(library.copied.prefix(3)) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.text).font(look.ui(13)).lineLimit(2)
                    Text(c.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(look.card(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.2)))
    }

    private func tile(_ icon: String, _ title: String, _ value: String, _ caption: String, alert: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: icon).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.title.weight(.semibold)).monospacedDigit()
                Text(caption).font(.caption).foregroundStyle(alert ? Color.red : .secondary).lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(look.card(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.2)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A bar in parts (done, reading, to read) over the whole.
struct ProgressBar: View {
    let parts: [(Int, Color)]
    let total: Int
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    if p.0 > 0 { RoundedRectangle(cornerRadius: 3).fill(p.1).frame(width: max(4, g.size.width * CGFloat(p.0) / CGFloat(max(total, 1)) - 2)) }
                }
                Spacer(minLength: 0)
            }
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15)))
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
