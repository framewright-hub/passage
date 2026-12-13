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
        DraftText.daysLeft(deadline)
    }

    static func load(_ items: [Drafts.Item], refs: [String: RefMeta]) -> [DraftSummary] {
        items.map { it in
            let text = (try? String(contentsOf: it.url, encoding: .utf8)) ?? ""
            let keys = Manuscript.citedKeys(text)
            return DraftSummary(url: it.url, title: it.title, modified: it.modified, words: DraftText.wordCount(text),
                                target: DraftText.target(text), deadline: DraftText.deadline(text),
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
    @State private var summaries: [DraftSummary] = []
    @State private var tourDone: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "sample.tourDone") ?? [])
    @State private var tourVisible = UserDefaults.standard.bool(forKey: "sample.tourVisible")

    var papers: [DocRow] { lib.docs.filter { !$0.isNote } }
    var today: Date { Calendar.current.startOfDay(for: Date()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.top, 22).padding(.bottom, 24)
                Rule()
                if SampleLibrary.isInstalled { sampleBanner; Rule() }
                if !lib.hasSources {
                    start.padding(.top, 24)
                } else {
                    // what is due comes first: the reading on the left, the drafts and the latest highlight beside it
                    HStack(alignment: .top, spacing: 0) {
                        reading.frame(maxWidth: .infinity, alignment: .topLeading).padding(.trailing, 40)
                        Rule(vertical: true)
                        VStack(alignment: .leading, spacing: 22) {
                            writing
                            highlights
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading).padding(.leading, 40)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 28)
                    Rule()
                    stats.padding(.vertical, 20)
                    Rule()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                        sources
                        matrix
                        RevisitCard(lib: lib, model: model)
                        copied
                    }
                    .padding(.top, 28)
                }
            }
            .padding(.horizontal, 54).padding(.bottom, 32)
            .frame(maxWidth: 1440, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Dashboard")
        .onAppear { refresh() }
        .onChange(of: drafts.items) { _, _ in refresh() }
        .onChange(of: lib.docs.count) { _, _ in refresh() }
    }

    func refresh() {
        drafts.refresh()
        summaries = DraftSummary.load(drafts.items, refs: lib.refs)
        tourVisible = UserDefaults.standard.bool(forKey: "sample.tourVisible")
        tourDone = Set(UserDefaults.standard.stringArray(forKey: "sample.tourDone") ?? [])
    }

    // MARK: navigation

    func open(doc d: DocRow) { model.selectedDoc = d.id; model.section = d.isNote ? .notes : .papers }
    func open(draft u: URL) { drafts.selected = u; model.section = .drafts }
    func open(reading key: String) { study.selected = key; model.section = .reading }
    func search(_ q: String) { model.section = .search; model.query = q }

    // MARK: header and numbers

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dashboard").font(look.title(40)).foregroundStyle(look.ink)
                Text(Date().formatted(date: .complete, time: .omitted)).font(look.ui(14.5)).foregroundStyle(look.muted)
            }
            Spacer()
            Button { lib.startIndexing() } label: { Label("Update Library", systemImage: "arrow.clockwise") }.disabled(lib.indexing)
            Button { model.section = .search; model.focusSearch += 1 } label: { Label("Search", systemImage: "magnifyingglass") }
            Button { drafts.newDraft(); model.section = .drafts } label: { Label("New Draft", systemImage: "square.and.pencil") }
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
    }

    /// The numbers of the library close the first screen; each one opens its section.
    private var stats: some View {
        let overdue = study.overdueCount
        let toRead = papers.filter { ["toRead", "reading"].contains(study.entry($0.citekey).status) }.count
        let all: [(String, String, String, String, SidebarSection, Bool)] = [
            ("Papers", "\(papers.count)", "\(lib.passageCount.formatted()) passages", "doc.richtext", .papers, false),
            ("Notes", "\(lib.docs.count - papers.count)", "searched with your papers", "note.text", .notes, false),
            ("Highlights", "\(lib.annotations.count)", "from your PDFs", "highlighter", .highlights, false),
            ("Drafts", "\(drafts.items.count)", "\(summaries.reduce(0) { $0 + $1.words }.formatted()) words written", "square.and.pencil", .drafts, false),
            ("To read", "\(toRead)", overdue > 0 ? "\(overdue) overdue" : "nothing overdue", "calendar.badge.clock", .reading, overdue > 0),
        ]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rule(vertical: true).padding(.trailing, 22) }
                stat(s.0, s.1, s.2, s.3, s.4, warn: s.5)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stat(_ title: String, _ value: String, _ note: String, _ icon: String, _ go: SidebarSection, warn: Bool = false) -> some View {
        Button { model.section = go } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(look.accent)
                    Text(title).foregroundStyle(look.muted)
                }
                .font(look.ui(14, .semibold))
                Text(value).font(look.title(32)).foregroundStyle(look.ink).monospacedDigit()
                Text(note).font(look.ui(14, warn ? .semibold : .regular)).foregroundStyle(warn ? look.danger : look.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .help("Open \(title)")
        .accessibilityElement(children: .combine)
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
            Step(id: "highlights", title: "See the highlights", detail: "Dozens of passages marked in the PDFs, with the comments written next to them, and filed under the chapters of the thesis.") { model.selectedHit = lib.annotations.first?.id; model.section = .highlights },
            Step(id: "draft", title: "Open a draft and export it", detail: "Citations turn into APA 7 and a reference list. Note 2023a and 2023b for the two Ortega papers.") { if let first { open(draft: first.url) } },
            Step(id: "check", title: "Find 3 planted mistakes", detail: "Open the second draft and press Check: a changed quote, a wrong page and an unknown source.") { if let review { open(draft: review.url) } },
            Step(id: "reading", title: "Look at the reading plan", detail: "Seven papers have a status. One is overdue on purpose.") { model.section = .reading },
            Step(id: "matrix", title: "Compare papers in the matrix", detail: "Sample, method and findings side by side. Three rows are filled, the rest is for you.") { model.section = .matrix },
        ]
    }

    /// One line for the sample library: what it is, the seven steps (folded until Show), and the two ways out.
    private var sampleBanner: some View {
        let about = "Every paper, author and number here is made up. Nothing of yours was changed. Removing the sample also removes its drafts, reading plan and matrix rows."
        let title = HStack(spacing: 10) {
            BrandMark(size: 18).foregroundStyle(look.tint)
            Text("You are looking at the sample library").font(look.ui(14.5, .semibold)).foregroundStyle(look.ink).lineLimit(1)
        }
        .help(about)
        let tour = HStack(spacing: 16) {
            Text("Seven things to try").font(look.ui(14.5)).foregroundStyle(look.ink)
            Text("\(steps.filter { tourDone.contains($0.id) }.count) of \(steps.count) done").font(look.ui(14.5)).foregroundStyle(look.ink).monospacedDigit()
            // the heading stays when the steps are hidden, so Show brings them back
            ChevronLink(title: tourVisible ? "Hide" : "Show") {
                tourVisible.toggle()
                UserDefaults.standard.set(tourVisible, forKey: "sample.tourVisible")
            }
            .help(tourVisible ? "Hide the seven steps" : "Show the seven steps again")
        }
        .lineLimit(1)
        let ways = HStack(spacing: 26) {
            Button("Use My Own Library") { model.settingsCategory = .library; model.section = .settings }
            Button("Remove Sample") { SampleLibrary.remove(lib: lib); refresh() }
        }
        .buttonStyle(.plain).font(look.ui(14.5)).foregroundStyle(look.ink).lineLimit(1)
        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { title; Spacer(minLength: 12); tour; Spacer(minLength: 12); ways }
                VStack(alignment: .leading, spacing: 10) {
                    HStack { title; Spacer(minLength: 12); ways }
                    tour
                }
            }
            // always in view: Remove Sample has no second question, so what it removes is said here
            Text(about).font(look.ui(13)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
            if tourVisible {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                        let done = tourDone.contains(s.id)
                        Button {
                            tourDone.insert(s.id)
                            UserDefaults.standard.set(Array(tourDone), forKey: "sample.tourDone")
                            s.go()
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: done ? "checkmark.circle.fill" : "\(i + 1).circle")
                                    .font(.title3).foregroundStyle(done ? look.success : look.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(look.ui(14, .semibold)).foregroundStyle(look.ink)
                                    Text(s.detail).font(look.ui(12.5)).foregroundStyle(look.muted).multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 9).fill(look.styled ? look.palette.card : Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(look.line))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }

    // MARK: cards

    private func dueText(_ d: Int) -> String {
        d > 1 ? "\(d) days left" : d == 1 ? "due tomorrow" : d == 0 ? "due today" : "\(-d) day\(d == -1 ? "" : "s") late"
    }

    private func sectionTitle(_ title: String, size: Double = 30, link: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(look.title(size)).foregroundStyle(look.ink)
            Spacer(minLength: 12)
            ChevronLink(title: link, action: action)
        }
    }

    private func bar(_ value: Double, height: CGFloat = 5) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(look.soft)
                Capsule().fill(look.tint).frame(width: max(height, g.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: height)
    }

    /// The two drafts whose deadline is nearest; the rest are one click away under All drafts.
    private var writing: some View {
        let shown = summaries.sorted { ($0.deadline ?? .distantFuture, $1.modified) < ($1.deadline ?? .distantFuture, $0.modified) }.prefix(2)
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Writing", link: "All drafts") { model.section = .drafts }.padding(.bottom, 8)
            if summaries.isEmpty {
                Text("No drafts yet. A draft is a paper you write here with citations from your library, exported as an APA 7 PDF or Word file.")
                    .font(look.ui(14.5)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
                Button("New Draft") { drafts.newDraft(); model.section = .drafts }
            }
            ForEach(shown) { s in
                Button { open(draft: s.url) } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(s.title).font(look.title(21)).foregroundStyle(look.ink).lineLimit(1)
                            if let t = s.target, t > 0 { bar(Double(s.words) / Double(t)) }
                            HStack(spacing: 14) {
                                Text(s.target.map { "\(s.words.formatted()) of \($0.formatted()) words" } ?? "\(s.words.formatted()) words").monospacedDigit()
                                Text("\(s.cited.count) source\(s.cited.count == 1 ? "" : "s")")
                                if !s.unknown.isEmpty {
                                    Text("\(s.unknown.count) unknown").fontWeight(.semibold).foregroundStyle(look.danger)
                                        .help("Cited but not in your library: \(s.unknown.joined(separator: ", "))")
                                }
                                Spacer(minLength: 8)
                                if let d = s.daysLeft {
                                    Text(dueText(d)).fontWeight(d < 0 ? .semibold : .regular).foregroundStyle(d < 0 ? look.danger : look.muted)
                                }
                            }
                            .font(look.ui(14)).foregroundStyle(look.muted).lineLimit(1)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 11 * look.scale, weight: .semibold)).foregroundStyle(look.ink)
                    }
                    .padding(.vertical, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .help("Open this draft, edited \(s.modified.formatted(.relative(presentation: .named)))")
                Rule()
            }
        }
    }

    /// The reading that is most urgent leads; the bar is the whole library; then what comes next.
    private var reading: some View {
        let entries = papers.map { ($0, study.entry($0.citekey)) }
        let done = entries.filter { $0.1.status == "done" }.count
        let now = entries.filter { $0.1.status == "reading" }.count
        let todo = entries.filter { $0.1.status == "toRead" }.count
        let rest = papers.count - done - now - todo
        let next = Array(entries.filter { $0.1.status != "done" && ($0.1.due != nil || $0.1.status == "reading") }
            .sorted { ($0.1.due ?? .distantFuture) < ($1.1.due ?? .distantFuture) }.prefix(4))
        func days(_ e: StudyEntry) -> Int? { e.due.map { Calendar.current.dateComponents([.day], from: today, to: $0).day ?? 0 } }
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Reading", link: "Reading list") { model.section = .reading }
            if papers.isEmpty {
                Text("Papers you add show up here with a status and a due date.").font(look.ui(14.5)).foregroundStyle(look.muted).padding(.top, 14)
            } else {
                if let (d, e) = next.first {
                    let n = days(e)
                    Button { open(reading: d.citekey) } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            Kicker(parts: [d.byline.isEmpty ? "Paper" : d.byline] + (n.map { $0 >= 0 ? [dueText($0)] : [] } ?? ["reading"]),
                                   warn: n.flatMap { $0 < 0 ? dueText($0) : nil })
                            Text(d.title).font(look.title(30)).foregroundStyle(look.ink).lineLimit(3)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .help("Open in the reading list")
                    .padding(.top, 26)
                } else {
                    Text("Nothing is planned. Open a paper in the reading list and give it a status or a due date.")
                        .font(look.ui(14.5)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
                }
                // one bar for the whole library: done, reading, to read, not planned
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(Array([(done, look.tint), (now, look.tint.opacity(0.55)), (todo, look.highlight), (rest, look.line)].enumerated()), id: \.offset) { _, p in
                            if p.0 > 0 { Capsule().fill(p.1).frame(width: max(5, g.size.width * CGFloat(p.0) / CGFloat(papers.count) - 3)) }
                        }
                    }
                }
                .frame(height: 8)
                .padding(.top, 22)
                .accessibilityHidden(true)
                Text("\(done) done  \u{00B7}  \(now) reading  \u{00B7}  \(todo) to read  \u{00B7}  \(rest) not planned")
                    .font(look.ui(14)).foregroundStyle(look.muted).monospacedDigit().padding(.top, 10).padding(.bottom, 6)
                ForEach(Array(next.dropFirst().enumerated()), id: \.element.0.id) { i, pair in
                    let (d, e) = pair
                    if i > 0 { Rule() }
                    Button { open(reading: d.citekey) } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(d.title).font(look.ui(15, .semibold)).foregroundStyle(look.ink).lineLimit(1)
                                Text(d.byline).font(look.ui(13.5)).foregroundStyle(look.muted).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if let n = days(e) {
                                Text(dueText(n)).font(look.ui(14, n <= 0 ? .semibold : .regular)).foregroundStyle(n <= 0 ? look.danger : look.muted).fixedSize()
                            } else {
                                Text("reading").font(look.ui(14)).foregroundStyle(look.muted).fixedSize()
                            }
                            Image(systemName: "chevron.right").font(.system(size: 11 * look.scale, weight: .semibold)).foregroundStyle(look.ink)
                        }
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                }
            }
        }
    }

    /// Which papers carry the writing: how many drafts cite each one, and which are not used anywhere yet.
    private var sources: some View {
        var uses: [String: [DraftSummary]] = [:]
        for s in summaries { for k in s.cited { uses[k, default: []].append(s) } }
        let used = papers.filter { uses[$0.citekey] != nil }.sorted { uses[$0.citekey]!.count > uses[$1.citekey]!.count }
        let unused = papers.filter { uses[$0.citekey] == nil }
        return DashCard(title: "Sources across your drafts", icon: "point.3.connected.trianglepath.dotted") {
            if papers.isEmpty || summaries.isEmpty {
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

    /// The latest highlight, marked the way it is in the PDF.
    private var highlights: some View {
        HStack(alignment: .top, spacing: 22) {
            Rectangle().fill(look.highlight).frame(width: 4)
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Recent highlights", size: 27, link: "All highlights") { model.section = .highlights }
                if let h = lib.annotations.first {
                    Button { model.selectedHit = h.id; model.section = .highlights } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(marked(h.text)).font(look.reading(19)).lineSpacing(look.leading + 3).lineLimit(4)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Text(lib.isNote(h) ? h.title : [h.bylineYear, h.pageLabel.map { "p. \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                .font(look.ui(14)).foregroundStyle(look.muted).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .help("Open this highlight on its page")
                } else {
                    Text("Highlights and comments you make in your PDFs (in Preview, Zotero or another reader) are collected here.")
                        .font(look.ui(14.5)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The quote on the highlighter's yellow, in dark ink in both light and dark (10:1 on the yellow).
    private func marked(_ text: String) -> AttributedString {
        var body = AttributedString(text)
        body.backgroundColor = look.highlight.opacity(0.9)
        body.foregroundColor = Color(hex: 0x292B49)
        var open = AttributedString("\u{201C}"), close = AttributedString("\u{201D}")
        open.foregroundColor = look.ink; close.foregroundColor = look.ink
        return open + body + close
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
