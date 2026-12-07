import SwiftUI
import AppKit

/// One draft as the dashboard shows it: progress, deadline and which sources it uses.
struct DraftSummary: Identifiable {
    var url: URL
    var title: String
    var modified: Date
    var words: Int
    var target: Int?
    var deadline: Date?
    var cited: [String]
    var unknown: [String]
    var id: URL { url }

    var daysLeft: Int? {
        deadline.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day ?? 0 }
    }

    static func load(_ items: [Drafts.Item], refs: [String: RefMeta]) -> [DraftSummary] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return items.map { it in
            let text = (try? String(contentsOf: it.url, encoding: .utf8)) ?? ""
            let p = Manuscript.parse(text)
            let words = p.body.split(whereSeparator: { $0.isWhitespace }).filter { !$0.hasPrefix("#") && !$0.hasPrefix("[@") }.count
            let keys = Manuscript.citedKeys(text)
            return DraftSummary(url: it.url, title: it.title, modified: it.modified, words: words,
                                target: p.meta["target"].flatMap { Int($0.filter(\.isNumber)) },
                                deadline: p.meta["deadline"].flatMap { f.date(from: $0) },
                                cited: keys.filter { refs[$0] != nil }, unknown: keys.filter { refs[$0] == nil })
        }
    }
}

/// A card with a title row; every dashboard block uses it.
struct DashCard<Content: View>: View {
    let title: String
    let icon: String
    var link: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        let look = Appearance.shared
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                if let link, let action {
                    Button(action: action) { HStack(spacing: 3) { Text(link); Image(systemName: "chevron.right").font(.caption2) } }
                        .buttonStyle(.plain).font(.callout).foregroundStyle(look.accent)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(look.styled ? look.palette.card : Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.18)))
    }
}

/// A row that opens something; the whole row is the button.
struct DashRow<Content: View>: View {
    var action: () -> Void
    @ViewBuilder var content: () -> Content
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                content()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

struct DashboardView: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var drafts = Drafts.shared
    @ObservedObject var study = Study.shared
    @ObservedObject var look = Appearance.shared
    @StateObject private var summaries = Box<[DraftSummary]>([])
    @StateObject private var tourDone = Box<Set<String>>(Set(UserDefaults.standard.stringArray(forKey: "sample.tourDone") ?? []))
    @StateObject private var tourVisible = Box(UserDefaults.standard.bool(forKey: "sample.tourVisible"))

    var papers: [DocRow] { lib.docs.filter { !$0.isNote } }
    var today: Date { Calendar.current.startOfDay(for: Date()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if SampleLibrary.isInstalled { sampleBanner }
                if !lib.hasSources {
                    start
                } else {
                    stats
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                        writing
                        reading
                        sources
                        matrix
                        highlights
                        copied
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1240, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Dashboard")
        .onAppear { refresh() }
        .onChange(of: drafts.items) { _, _ in refresh() }
        .onChange(of: lib.docs.count) { _, _ in refresh() }
    }

    func refresh() {
        drafts.refresh()
        summaries.value = DraftSummary.load(drafts.items, refs: lib.refs)
        tourVisible.value = UserDefaults.standard.bool(forKey: "sample.tourVisible")
        tourDone.value = Set(UserDefaults.standard.stringArray(forKey: "sample.tourDone") ?? [])
    }

    // MARK: navigation

    func open(doc d: DocRow) { model.selectedDoc = d.id; model.section = d.isNote ? .notes : .papers }
    func open(draft u: URL) { drafts.selected = u; model.section = .drafts }
    func open(reading key: String) { study.selected = key; model.section = .reading }
    func search(_ q: String) { model.section = .search; model.query = q }

    // MARK: header and numbers

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Dashboard").font(look.ui(26, .bold))
                Text(Date().formatted(date: .complete, time: .omitted)).foregroundStyle(.secondary)
            }
            Spacer()
            Button { drafts.newDraft(); model.section = .drafts } label: { Label("New Draft", systemImage: "square.and.pencil") }
            Button { model.section = .search; model.focusSearch += 1 } label: { Label("Search", systemImage: "text.magnifyingglass") }
            Button { lib.startIndexing() } label: { Label("Update Library", systemImage: "arrow.clockwise") }.disabled(lib.indexing)
        }
    }

    private var stats: some View {
        let overdue = study.overdueCount
        let toRead = papers.filter { ["toRead", "reading"].contains(study.entry($0.citekey).status) }.count
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            stat("Papers", "\(papers.count)", "\(lib.passageCount.formatted()) passages", "doc.richtext", .papers)
            stat("Notes", "\(lib.docs.count - papers.count)", "searched with your papers", "note.text", .notes)
            stat("Highlights", "\(lib.annotations.count)", "from your PDFs", "highlighter", .highlights)
            stat("Drafts", "\(drafts.items.count)", "\(summaries.value.reduce(0) { $0 + $1.words }.formatted()) words written", "square.and.pencil", .drafts)
            stat("To read", "\(toRead)", overdue > 0 ? "\(overdue) overdue" : "nothing overdue", "calendar.badge.clock", .reading, warn: overdue > 0)
        }
    }

    private func stat(_ title: String, _ value: String, _ note: String, _ icon: String, _ go: SidebarSection, warn: Bool = false) -> some View {
        Button { model.section = go } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon).foregroundStyle(look.accent)
                    Text(title).foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.callout)
                Text(value).font(look.ui(26, .semibold)).monospacedDigit()
                Text(note).font(.caption).foregroundStyle(warn ? Appearance.shared.danger : .secondary).lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(look.styled ? look.palette.card : Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .help("Open \(title)")
    }

    /// Nothing in the library yet: say what to do, with both ways in.
    private var start: some View {
        DashCard(title: "Start here", icon: "sparkles") {
            Text("Passage has nothing to search yet. Add your Zotero library, a folder of PDFs or your notes. To look around first, use the sample library: made-up papers, notes and drafts that you can remove with one click.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Add My Library") { model.settingsCategory = .library; model.section = .settings }.buttonStyle(.borderedProminent)
                Button("Try the Sample Library") { SampleLibrary.install(lib: lib); refresh() }
            }
        }
    }

    // MARK: sample library guide

    private struct Step { let id: String; let title: String; let detail: String; let go: () -> Void }

    private var steps: [Step] {
        let scan = papers.first { $0.citekey == "nakamura2020interrogation" }
        let first = drafts.items.first { $0.url.lastPathComponent.hasPrefix("Sample paper") }
        let review = drafts.items.first { $0.url.lastPathComponent.hasPrefix("Sample review") }
        return [
            Step(id: "search", title: "Search by meaning", detail: "Runs \u{201C}are confident witnesses usually right\u{201D}. None of the papers use these words.") { search("are confident witnesses usually right") },
            Step(id: "scan", title: "Open a scanned paper", detail: "This one is a picture of pages. Passage read it with text recognition.") { if let scan { open(doc: scan) } },
            Step(id: "highlights", title: "See the highlights", detail: "Three passages marked in the PDFs, with the comments written next to them.") { model.selectedHit = lib.annotations.first?.id; model.section = .highlights },
            Step(id: "draft", title: "Open a draft and export it", detail: "Citations turn into APA 7 and a reference list. Note 2023a and 2023b for the two Ortega papers.") { if let first { open(draft: first.url) } },
            Step(id: "check", title: "Find 3 planted mistakes", detail: "Open the second draft and press Check: a changed quote, a wrong page and an unknown source.") { if let review { open(draft: review.url) } },
            Step(id: "reading", title: "Look at the reading plan", detail: "Seven papers have a status. One is overdue on purpose.") { model.section = .reading },
            Step(id: "matrix", title: "Compare papers in the matrix", detail: "Sample, method and findings side by side. Three rows are filled, the rest is for you.") { model.section = .matrix },
        ]
    }

    private var sampleBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "graduationcap.fill").font(.title2).foregroundStyle(look.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You are looking at the sample library").font(.headline)
                    Text("Every paper, author and number here is made up. Nothing of yours was changed. Removing the sample also removes its drafts, reading plan and matrix rows.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Use My Own Library") { model.settingsCategory = .library; model.section = .settings }
                Button("Remove Sample") { SampleLibrary.remove(lib: lib); refresh() }
            }
            if tourVisible.value {
                Divider()
                HStack {
                    Text("Seven things to try").font(.subheadline.weight(.semibold))
                    Text("\(steps.filter { tourDone.value.contains($0.id) }.count) of \(steps.count) done").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Hide") { UserDefaults.standard.set(false, forKey: "sample.tourVisible"); tourVisible.value = false }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                        let done = tourDone.value.contains(s.id)
                        Button {
                            tourDone.value.insert(s.id)
                            UserDefaults.standard.set(Array(tourDone.value), forKey: "sample.tourDone")
                            s.go()
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: done ? "checkmark.circle.fill" : "\(i + 1).circle")
                                    .font(.title3).foregroundStyle(done ? Appearance.shared.success : look.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(.callout.weight(.semibold))
                                    Text(s.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 9).fill(.background.opacity(0.6)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(look.accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(look.accent.opacity(0.35)))
    }

    // MARK: cards

    private func dueText(_ d: Int) -> String {
        d > 1 ? "\(d) days left" : d == 1 ? "due tomorrow" : d == 0 ? "due today" : "\(-d) day\(d == -1 ? "" : "s") late"
    }

    private var writing: some View {
        DashCard(title: "Writing", icon: "square.and.pencil", link: "All drafts", action: { model.section = .drafts }) {
            if summaries.value.isEmpty {
                Text("No drafts yet. A draft is a paper you write here with citations from your library, exported as an APA 7 PDF or Word file.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("New Draft") { drafts.newDraft(); model.section = .drafts }
            }
            ForEach(summaries.value.sorted { ($0.deadline ?? .distantFuture, $1.modified) < ($1.deadline ?? .distantFuture, $0.modified) }.prefix(5)) { s in
                DashRow(action: { open(draft: s.url) }) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.title).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            if let d = s.daysLeft {
                                Text(dueText(d)).font(.caption).foregroundStyle(d < 0 ? Appearance.shared.danger : d <= 3 ? .orange : .secondary)
                            }
                        }
                        if let t = s.target, t > 0 {
                            ProgressView(value: Double(min(s.words, t)), total: Double(t)).tint(look.accent)
                        }
                        HStack(spacing: 10) {
                            Text(s.target.map { "\(s.words.formatted()) of \($0.formatted()) words" } ?? "\(s.words.formatted()) words").monospacedDigit()
                            Text("\(s.cited.count) source\(s.cited.count == 1 ? "" : "s")")
                            if !s.unknown.isEmpty {
                                Label("\(s.unknown.count) unknown", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                                    .help("Cited but not in your library: \(s.unknown.joined(separator: ", "))")
                            }
                            Spacer()
                            Text("edited \(s.modified.formatted(.relative(presentation: .named)))")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if s.id != summaries.value.last?.id { Divider() }
            }
        }
    }

    private var reading: some View {
        let entries = papers.map { ($0, study.entry($0.citekey)) }
        let done = entries.filter { $0.1.status == "done" }.count
        let now = entries.filter { $0.1.status == "reading" }.count
        let todo = entries.filter { $0.1.status == "toRead" }.count
        let next = entries.filter { $0.1.status != "done" && ($0.1.due != nil || $0.1.status == "reading") }
            .sorted { ($0.1.due ?? .distantFuture) < ($1.1.due ?? .distantFuture) }.prefix(5)
        return DashCard(title: "Reading", icon: "calendar.badge.clock", link: "Reading list", action: { model.section = .reading }) {
            if papers.isEmpty {
                Text("Papers you add show up here with a status and a due date.").font(.callout).foregroundStyle(.secondary)
            } else {
                // one bar for the whole library: done, reading, to read, not planned
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(Array([(done, look.accent), (now, look.accent.opacity(0.55)), (todo, look.accent.opacity(0.28)),
                                       (papers.count - done - now - todo, Color.secondary.opacity(0.18))].enumerated()), id: \.offset) { _, p in
                            if p.0 > 0 { RoundedRectangle(cornerRadius: 3).fill(p.1).frame(width: max(4, g.size.width * CGFloat(p.0) / CGFloat(papers.count) - 2)) }
                        }
                    }
                }
                .frame(height: 8)
                Text("\(done) done · \(now) reading · \(todo) to read · \(papers.count - done - now - todo) not planned")
                    .font(.caption).foregroundStyle(.secondary)
                if next.isEmpty {
                    Text("Nothing is planned. Open a paper in the reading list and give it a status or a due date.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(next), id: \.0.id) { d, e in
                    DashRow(action: { open(reading: d.citekey) }) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.title).font(.callout).lineLimit(1)
                            Text(d.byline).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let due = e.due {
                            let days = Calendar.current.dateComponents([.day], from: today, to: due).day ?? 0
                            Text(dueText(days)).font(.caption).foregroundStyle(days < 0 ? Appearance.shared.danger : days <= 2 ? .orange : .secondary)
                        } else {
                            Text("reading").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// Which papers carry the writing: how many drafts cite each one, and which are not used anywhere yet.
    private var sources: some View {
        var uses: [String: [DraftSummary]] = [:]
        for s in summaries.value { for k in s.cited { uses[k, default: []].append(s) } }
        let used = papers.filter { uses[$0.citekey] != nil }.sorted { uses[$0.citekey]!.count > uses[$1.citekey]!.count }
        let unused = papers.filter { uses[$0.citekey] == nil }
        return DashCard(title: "Sources across your drafts", icon: "point.3.connected.trianglepath.dotted") {
            if papers.isEmpty || summaries.value.isEmpty {
                Text("When you cite papers in drafts, this shows which papers you rely on and which you have not used yet.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(used.count) of \(papers.count) papers are cited in at least one draft.").font(.caption).foregroundStyle(.secondary)
                ForEach(used.prefix(5)) { d in
                    let n = uses[d.citekey]!.count
                    DashRow(action: { open(doc: d) }) {
                        Text(d.byline.isEmpty ? d.title : d.byline).font(.callout).lineLimit(1)
                        Spacer()
                        Text("\(n) draft\(n == 1 ? "" : "s")").font(.caption).monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(look.accent.opacity(0.15)))
                            .help(uses[d.citekey]!.map(\.title).joined(separator: "\n"))
                    }
                }
                if !unused.isEmpty {
                    Divider()
                    Text("Not cited yet").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(unused.prefix(4)) { d in
                        DashRow(action: { open(doc: d) }) {
                            Text(d.byline.isEmpty ? d.title : d.byline).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                        }
                    }
                    if unused.count > 4 { Text("and \(unused.count - 4) more").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var matrix: some View {
        let filled = papers.filter { !study.entry($0.citekey).findings.isEmpty }.count
        return DashCard(title: "Literature matrix", icon: "tablecells", link: "Open matrix", action: { model.section = .matrix }) {
            if papers.isEmpty {
                Text("One row per paper: sample, method and findings side by side.").font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView(value: Double(filled), total: Double(max(papers.count, 1))).tint(look.accent)
                Text("\(filled) of \(papers.count) papers have their findings written down.").font(.callout)
                let missing = papers.filter { study.entry($0.citekey).findings.isEmpty && study.entry($0.citekey).status == "done" }
                if !missing.isEmpty {
                    Text("Read but not in the matrix: \(missing.map { $0.byline.isEmpty ? $0.title : $0.byline }.prefix(3).joined(separator: "; "))")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var highlights: some View {
        DashCard(title: "Recent highlights", icon: "highlighter", link: "All highlights", action: { model.section = .highlights }) {
            if lib.annotations.isEmpty {
                Text("Highlights and comments you make in your PDFs (in Preview, Zotero or another reader) are collected here.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lib.annotations.prefix(3), id: \.chunkID) { h in
                DashRow(action: { model.selectedHit = h.id; model.section = .highlights }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.text).font(look.reading(13.5)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(lib.citation(h)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var copied: some View {
        DashCard(title: "Recently copied", icon: "doc.on.clipboard", link: "History", action: { model.section = .copied }) {
            if lib.history.isEmpty {
                Text("Passages you copy with their citation are kept here, so you can find them again while writing.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lib.history.prefix(3)) { r in
                DashRow(action: { model.selectedCopy = r.id; model.section = .copied }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).font(look.reading(13.5)).lineLimit(2).multilineTextAlignment(.leading)
                        Text("\(r.citation) · \(r.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
