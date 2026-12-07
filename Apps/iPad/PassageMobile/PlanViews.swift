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
            // in a narrow window "5 days left" goes under the date instead of being cut to "5 days..."
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { dueToggle(e); duePicker(e); dueText(e); Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) { dueToggle(e); duePicker(e); Spacer(minLength: 0) }
                    dueText(e)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.card(scheme)))
    }

    private func dueToggle(_ e: StudyEntry) -> some View {
        Toggle("Due date", isOn: Binding(get: { e.due != nil }, set: { on in
            study.setDue(doc.citekey, on ? Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) : nil,
                         title: doc.title)
        }))
        .fixedSize()
        .disabled(e.status == "done")
    }

    @ViewBuilder private func duePicker(_ e: StudyEntry) -> some View {
        if let due = e.due {
            DatePicker("Due", selection: Binding(get: { due }, set: { study.setDue(doc.citekey, $0, title: doc.title) }),
                       displayedComponents: .date)
                .labelsHidden()
        }
    }

    @ViewBuilder private func dueText(_ e: StudyEntry) -> some View {
        if let due = e.due {
            Text(StudyBook.dueText(due)).font(.footnote)
                .foregroundStyle(StudyBook.isOverdue(e) ? Desk.danger.of(scheme) : Theme.secondaryText(scheme))
        }
    }
}

/// A due date as a small label: red when late.
struct DueLabel: View {
    let entry: StudyEntry
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let due = entry.due, entry.status != "done" {
            Text(StudyBook.dueText(due)).font(.caption).monospacedDigit()
                .foregroundStyle(StudyBook.isOverdue(entry) ? Desk.danger.of(scheme) : Theme.secondaryText(scheme))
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
        .scrollContentBackground(.hidden).background(look.content(scheme))
        .overlay { if papers.isEmpty { Text("Papers you add show up here with a status and a due date.").muted().padding() } }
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
                    Text(d.byline).font(look.ui(13)).muted()
                }
                Spacer(minLength: 8)
                DueLabel(entry: study.entry(d.citekey))
            }
            .padding(.vertical, look.rowPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .deskRow(model.selectedDoc == d.id, look, scheme)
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
        .scrollContentBackground(.hidden).background(look.content(scheme))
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
                Text(d.byline).font(look.ui(13)).muted()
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
        .deskRow(model.selectedDoc == d.id, look, scheme)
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
                Text(MobileLibrary.citation(doc)).font(look.ui(15)).muted()
                HStack(spacing: 10) {
                    Button { assistant.fillMatrix(doc, library: library) } label: { Label("Fill with AI", systemImage: "sparkles") }
                        .buttonStyle(.bordered)
                        .disabled(!assistant.isOn || assistant.filling.contains(doc.citekey))
                    if assistant.filling.contains(doc.citekey) { ProgressView() }
                    if !assistant.isOn {
                        Text("Turn on the AI helper in Settings.").font(.caption).muted()
                    } else if study.entry(doc.citekey).aiFilled {
                        Text("Proposed by the AI helper from the paper's passages; check it before you rely on it.").font(.caption).foregroundStyle(.orange)
                    }
                }
                if !assistant.status.isEmpty && !assistant.busy { Text(assistant.status).font(.caption).muted() }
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
            Text(hint).font(.caption).muted()
            TextEditor(text: Binding(get: { study.entry(doc.citekey)[keyPath: path] },
                                     set: { study.setField(doc.citekey, path, $0) }))
                .font(look.reading(16))
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.readingBG(scheme)))
                .foregroundStyle(look.readingText(scheme))
                .accessibilityLabel(title)
        }
    }
}

/// Today, the Study Desk dashboard: the draft to go back to, what is due, how far the reading is, the matrix, the
/// library and what was copied last. Real data only; every card opens its section. Three columns on a full screen
/// iPad, two in a wide Split View, one when the window is narrow. Columns end together.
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

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(look.ui(14, .semibold)).foregroundStyle(look.muted(scheme))
                    Text(greeting).font(Theme.serif(34)).foregroundStyle(look.text(scheme))
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.bottom, 4)

                if library.usingSample {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "graduationcap").font(.title3).foregroundStyle(look.accentText(scheme))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("You are looking at the sample library").font(look.ui(15, .semibold))
                            Text("Every paper, author and number here is made up. Try a search in your own words, open a paper on its page, or give a paper a due date.")
                                .font(look.ui(13)).foregroundStyle(look.muted(scheme))
                        }
                    }
                    .foregroundStyle(look.text(scheme))
                    .deskCard(look.card(scheme), padding: 16)
                    .fixedSize(horizontal: false, vertical: true)
                }

                columns
            }
            .padding(24)
            .frame(maxWidth: 1240, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { g in
                Color.clear.onAppear { width.value = g.size.width }.onChange(of: g.size.width) { _, w in width.value = w }
            })
        }
        .background(look.content(scheme))
        .navigationTitle("Today")
        .inlineTitle()
    }

    @ViewBuilder private var columns: some View {
        // the width in text units: with large text (Dynamic Type or the app's own size) the cards drop to fewer columns
        let room = width.value / max(1, look.scale)
        if room >= 900 {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) { continueCard; dueCard }
                VStack(spacing: 16) { readingCard; matrixCard }
                VStack(spacing: 16) { libraryCard; copiedCard }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if room >= 560 {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) { continueCard; dueCard; matrixCard }
                VStack(spacing: 16) { readingCard; libraryCard; copiedCard }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 16) { continueCard; dueCard; readingCard; matrixCard; libraryCard; copiedCard }
        }
    }

    // MARK: cards

    /// The one dark card: the draft with the nearest deadline, or the newest one.
    private var continueCard: some View {
        let texts = drafts.items.map { d in (d, (try? String(contentsOf: d.url, encoding: .utf8)) ?? "") }
        let pick = texts.min { a, b in
            (DraftText.deadline(a.1) ?? .distantFuture) < (DraftText.deadline(b.1) ?? .distantFuture)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Continue").font(look.ui(13, .semibold)).foregroundStyle(Desk.onDark2)
            if let (d, text) = pick {
                let words = DraftText.wordCount(text), goal = DraftText.target(text)
                // asks for its height, or the card (fixed to its ideal height in a row) cut the title to one line in portrait
                Text(d.title).font(Theme.serif(24)).foregroundStyle(Desk.onDark).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                let count = Text(goal.map { "\(words.formatted()) of \($0.formatted()) words" } ?? "\(words.formatted()) words")
                let left = DraftText.daysLeft(DraftText.deadline(text)).map { Text(DraftText.dueText($0)) }
                // side by side while they fit on one line, one under the other with large text
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { count.fixedSize(); left?.fixedSize() }
                    VStack(alignment: .leading, spacing: 2) { count; left }
                }
                .font(look.ui(14)).monospacedDigit().foregroundStyle(Desk.onDark2)
                if let goal, goal > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Desk.onDark.opacity(0.18))
                            Capsule().fill(look.lamp).frame(width: g.size.width * min(1, CGFloat(words) / CGFloat(goal)))
                        }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                Button { model.open(.drafts); drafts.selected = d.url; model.compactColumn = .detail } label: {
                    Label("Resume writing", systemImage: "pencil.line")
                }
                .buttonStyle(DeskButtonStyle(fill: look.lamp, text: look.onLamp))
            } else {
                Text("Start your paper").font(Theme.serif(24)).foregroundStyle(Desk.onDark)
                Text("Write with citations from your library and check the draft before you hand it in.")
                    .font(look.ui(14)).foregroundStyle(Desk.onDark2)
                Spacer(minLength: 4)
                Button { model.open(.drafts) } label: { Label("New draft", systemImage: "square.and.pencil") }
                    .buttonStyle(DeskButtonStyle(fill: look.lamp, text: look.onLamp))
            }
        }
        .deskCard(look.darkCard(scheme), padding: 20)
    }

    private var dueCard: some View {
        let due = papers.filter { let e = study.entry($0.citekey); return e.due != nil && e.status != "done" }
            .sorted { (study.entry($0.citekey).due ?? .distantFuture) < (study.entry($1.citekey).due ?? .distantFuture) }
        return VStack(alignment: .leading, spacing: 10) {
            header("Due soon", "Reading list") { model.open(.reading) }
            if due.isEmpty {
                Text(papers.isEmpty ? "Papers you add show up here with a due date."
                                    : "Nothing is due. Open a paper and give it a due date.")
                    .font(look.ui(14)).foregroundStyle(look.muted(scheme))
            }
            ForEach(due.prefix(4)) { d in
                let e = study.entry(d.citekey)
                // Today has no detail column: the paper opens in the Reading List
                Button { model.open(.reading); model.choose(d) } label: {
                    HStack(spacing: 12) {
                        if let date = e.due { DateTile(date: date, late: StudyBook.isOverdue(e)) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title).font(look.ui(15, .semibold)).foregroundStyle(look.text(scheme)).lineLimit(1)
                            Text([d.byline, e.due.map { StudyBook.dueText($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(look.ui(13)).lineLimit(1)
                                .foregroundStyle(StudyBook.isOverdue(e) ? look.danger(scheme) : look.muted(scheme))
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        .deskCard(look.card(scheme))
    }

    private var readingCard: some View {
        let parts = [count("done"), count("reading"), count("toRead")]
        let none = max(0, papers.count - parts.reduce(0, +))
        let all = parts + [none]
        let names = ["Done", "Reading", "To read", "Not planned"]
        return VStack(alignment: .leading, spacing: 12) {
            header("Reading", "Plan") { model.open(.reading) }
            HStack(spacing: 18) {
                ReadingRing(values: all, colors: (0..<4).map(ringColor))
                    .frame(width: 104 * ring, height: 104 * ring)
                    .overlay {
                        VStack(spacing: 0) {
                            Text("\(parts[0])").font(Theme.serif(26)).monospacedDigit()
                            Text("of \(papers.count) read").font(look.ui(12)).foregroundStyle(look.muted(scheme))
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .padding(.horizontal, 16 * ring)
                        .foregroundStyle(look.text(scheme))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(parts[0]) of \(papers.count) papers read")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<4, id: \.self) { i in
                        HStack(spacing: 8) {
                            Circle().fill(ringColor(i)).frame(width: 10, height: 10)
                                .overlay(Circle().strokeBorder(look.line(scheme)))
                            Text(names[i]).font(look.ui(14)).foregroundStyle(look.text(scheme)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Text("\(all[i])").font(look.ui(14, .semibold)).monospacedDigit().foregroundStyle(look.text(scheme))
                        }
                    }
                }
            }
        }
        .deskCard(look.card(scheme))
    }

    /// The ring grows with the text, so its label stays inside it.
    private var ring: CGFloat { CGFloat(min(max(look.scale, 1), 1.8)) }

    private func ringColor(_ i: Int) -> Color {
        look.style == nil ? Desk.ring[i].of(scheme) : look.accent.opacity([1, 0.65, 0.35, 0.12][i])
    }

    private var matrixCard: some View {
        let filled = papers.filter { !study.entry($0.citekey).findings.isEmpty }.count
        let missing = papers.filter { study.entry($0.citekey).status == "done" && study.entry($0.citekey).findings.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            header("Literature matrix", "Matrix") { model.open(.matrix) }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(filled)").font(Theme.serif(30)).monospacedDigit()
                Text("of \(papers.count) papers have findings").font(look.ui(14)).foregroundStyle(look.muted(scheme))
            }
            .foregroundStyle(look.text(scheme))
            HStack(spacing: 3) {
                ForEach(0..<max(papers.count, 1), id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(i < filled ? look.accentText(scheme) : look.card2(scheme))
                        .frame(height: 14)
                }
            }
            .accessibilityHidden(true)
            if !missing.isEmpty {
                Text("Read but not in the matrix: " + missing.prefix(3).map { $0.byline.isEmpty ? $0.title : $0.byline }.joined(separator: "; "))
                    .font(look.ui(13)).foregroundStyle(look.muted(scheme))
            }
        }
        .deskCard(look.card(scheme))
    }

    private var libraryCard: some View {
        let notes = library.docs.count - papers.count
        let marks = library.docs.reduce(0) { $0 + $1.annotations }
        return VStack(alignment: .leading, spacing: 10) {
            header("Library", "All") { model.open(.all) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                figure("Papers", papers.count) { model.open(.papers) }
                figure("Notes", notes) { model.open(.notes) }
                figure("Highlights", marks) { model.open(.highlights) }
                figure("Passages", Int(library.counts.chunks)) { model.open(.search) }
            }
        }
        .deskCard(look.card(scheme))
    }

    private var copiedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Recent copied", "All") { model.open(.copied) }
            if library.copied.isEmpty {
                Text("Passages you copy with their citation are kept here.").font(look.ui(14)).foregroundStyle(look.muted(scheme))
            }
            ForEach(library.copied.prefix(3)) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Text("“\(c.text)”").font(look.reading(14)).foregroundStyle(look.text(scheme)).lineLimit(2)
                    Text([c.title, c.date.formatted(.relative(presentation: .named))].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(look.ui(12)).foregroundStyle(look.muted(scheme)).lineLimit(1)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(look.lamp).frame(width: 3) }
            }
        }
        .deskCard(look.card(scheme))
    }

    // MARK: parts

    private func header(_ title: String, _ link: String, _ action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Theme.serif(19)).foregroundStyle(look.text(scheme)).accessibilityAddTraits(.isHeader)
            Spacer()
            // "All" is about 20 pt wide; the target stays 44 by 44
            Button(action: action) {
                Text(link).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .font(look.ui(14, .semibold)).foregroundStyle(look.accentText(scheme))
        }
    }

    private func figure(_ title: String, _ value: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value.formatted()).font(Theme.serif(24)).monospacedDigit().foregroundStyle(look.text(scheme))
                Text(title).font(look.ui(13)).foregroundStyle(look.muted(scheme)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.card2(scheme)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A small calendar leaf: the day large, the month above it.
struct DateTile: View {
    let date: Date
    var late = false
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated))).font(look.ui(11, .semibold)).textCase(.uppercase)
                .foregroundStyle(late ? look.danger(scheme) : look.muted(scheme))
            Text(date.formatted(.dateTime.day())).font(Theme.serif(20)).monospacedDigit().foregroundStyle(look.text(scheme))
        }
        .frame(width: 48, height: 48)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.card2(scheme)))
        .accessibilityHidden(true)
    }
}

/// The reading status as a ring of parts: done, reading, to read, not planned.
struct ReadingRing: View {
    let values: [Int]
    let colors: [Color]
    var body: some View {
        let total = max(values.reduce(0, +), 1)
        ZStack {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                let start = CGFloat(values.prefix(i).reduce(0, +)) / CGFloat(total)
                Circle()
                    .trim(from: start, to: start + CGFloat(v) / CGFloat(total))
                    .stroke(colors[i], style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(7)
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
