import SwiftUI
import Translation
import PDFKit
import Combine

enum SidebarSection: Hashable { case dashboard, search, all, papers, notes, highlights, copied, drafts, ask, reading, matrix, map, synthesis, settings }

/// State of the main window that is not shared with the quick panel.
final class MainModel: ObservableObject {
    @Published var section: SidebarSection = .dashboard
    @Published var query = ""
    @Published var results: [Hit] = []
    @Published var searched = false
    @Published var selectedHit: Int64?
    @Published var selectedDoc: Int64?
    /// the page a passage://open link asked for; any other choice of document starts again at the first page
    @Published var docPage: Int?
    @Published var selectedCopy: UUID?
    @Published var flash = ""
    /// nil shows the tiles of all settings
    @Published var settingsCategory: SettingsCategory? = nil
    /// all, papers, highlights, notes
    @Published var filter = "all"
    /// publication year range (nil = open): set in the search header
    @Published var fromYear: Int?
    @Published var toYear: Int?
    @Published var focusSearch = 0
    private var bag = Set<AnyCancellable>()
    let lib: Library

    init(lib: Library) {
        self.lib = lib
        $query.debounce(for: .milliseconds(160), scheduler: RunLoop.main).removeDuplicates()
            .sink { [weak self] q in self?.runSearch(q) }.store(in: &bag)
        Publishers.CombineLatest($fromYear, $toYear).dropFirst().removeDuplicates { $0 == $1 }
            .sink { [weak self] _, _ in guard let self, !self.query.isEmpty else { return }; self.runSearch(self.query) }.store(in: &bag)
        $selectedDoc.removeDuplicates().sink { [weak self] _ in self?.docPage = nil }.store(in: &bag)
        // results found while the index was still being built are refreshed when it changes
        lib.$passageCount.removeDuplicates().dropFirst()
            .sink { [weak self] _ in guard let self, !self.query.isEmpty else { return }; self.runSearch(self.query) }.store(in: &bag)
    }

    func runSearch(_ q: String) {
        lib.search(q, limit: hitFilter.fromYear != nil || hitFilter.toYear != nil ? 80 : 12) { [weak self] hits in
            guard let self, q == self.query else { return }
            self.results = hits
            self.searched = q.trimmingCharacters(in: .whitespaces).count >= 3
            if !hits.contains(where: { $0.id == self.selectedHit }) { self.selectedHit = hits.first?.id }
        }
    }

    func show(flash text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) { flash = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard self?.flash == text else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.flash = "" }
        }
    }

    var hitFilter: HitFilter { HitFilter(fromYear: fromYear, toYear: toYear, kind: filter) }

    var shownResults: [Hit] { hitFilter.apply(results) }

    /// Previous and next result (toolbar and Command-arrow keys).
    func step(_ d: Int) {
        let list = section == .highlights ? lib.annotations : shownResults
        guard !list.isEmpty else { return }
        // when the filters hid the chosen result, Search shows the first one: step from that, not from nowhere
        let i = list.firstIndex { $0.id == selectedHit } ?? (section == .search ? 0 : -1)
        selectedHit = list[max(0, min(list.count - 1, i + d))].id
    }

    /// The passage whose quote is on screen now: what Shift-Command-C and Option-Command-C copy.
    var displayedHit: Hit? {
        switch section {
        case .search: return shownResults.first { $0.id == selectedHit } ?? shownResults.first
        case .highlights: return currentHit
        default: return nil
        }
    }

    var currentHit: Hit? {
        switch section {
        case .search: return results.first { $0.id == selectedHit }
        case .highlights: return lib.annotations.first { $0.id == selectedHit }
        default: return nil
        }
    }
}

// MARK: - Root

/// The Reading Room: the top bar, then one section. Search and Highlights put the page next to the quote,
/// lists sit next to what they open, and the dashboard, matrix, drafts and settings use the whole width.
struct MainView: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var setup = Setup.shared
    @ObservedObject var look = Appearance.shared

    var body: some View {
        VStack(spacing: 0) {
            TopBar(lib: lib, model: model)
            section.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(look.ink)
        .background(look.styled ? AnyView(ChromeBackground(sidebar: false)) : AnyView(Color(nsColor: .windowBackgroundColor)))
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if !model.flash.isEmpty {
                Label(model.flash, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(look.tint)
        .frame(minWidth: 1000, minHeight: 620)
        .sheet(isPresented: $setup.showing) { SetupWizardView(lib: lib).tint(look.tint) }
        .background {
            // Command-F jumps to the search field from anywhere in the window
            Button("") { model.section = .search; model.focusSearch += 1 }.keyboardShortcut("f", modifiers: .command).hidden()
            if model.section == .search || model.section == .highlights {
                Button("") { model.step(-1) }.keyboardShortcut(.upArrow, modifiers: .command).hidden()
                Button("") { model.step(1) }.keyboardShortcut(.downArrow, modifiers: .command).hidden()
                // Copying by keyboard lives here, on buttons that are always in the window, and asks the model for the
                // passage on screen at the moment of the press. On the visible buttons the shortcut kept the passage
                // it was made with.
                Button("") { if let h = model.displayedHit { model.show(flash: lib.copy(h, mode: 0)) } }
                    .keyboardShortcut("c", modifiers: [.command, .shift]).hidden()
                Button("") { if let h = model.displayedHit, !lib.isNote(h) { model.show(flash: lib.copy(h, mode: 1)) } }
                    .keyboardShortcut("c", modifiers: [.command, .option]).hidden()
            }
        }
        .id(look.styleID)
    }

    @ViewBuilder var section: some View {
        switch model.section {
        case .search:
            SearchRoom(lib: lib, model: model).chrome()
        case .highlights:
            HighlightRoom(lib: lib, model: model).chrome()
        case .dashboard, .matrix, .drafts, .settings:
            WideColumn(lib: lib, model: model).chrome()
        default:
            PaneSplit(key: "list", fraction: 0.32, minLeading: 300, minTrailing: 440) {
                VStack(spacing: 0) {
                    header
                    ContentColumn(lib: lib, model: model)
                }
                .chrome()
            } trailing: {
                DetailColumn(lib: lib, model: model).chrome()
            }
        }
    }

    /// What the list is, where the window title used to say it.
    @ViewBuilder var header: some View {
        switch model.section {
        case .all: PaneHeader(title: "All Documents", subtitle: "\(lib.docs.count) documents") {}
        case .papers: PaneHeader(title: "Papers", subtitle: "\(lib.docs.filter { !$0.isNote }.count) documents") {}
        case .notes: PaneHeader(title: "Notes", subtitle: "\(lib.docs.filter { $0.isNote }.count) documents") {}
        case .copied:
            PaneHeader(title: "Copied", subtitle: "\(lib.history.count) items") {
                if !lib.history.isEmpty {
                    Button { CopiedList.copyAllCitations(lib: lib, model: model) } label: { Label("Copy all citations", systemImage: "list.bullet.clipboard").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless).help("Copy the distinct sources you have cited, one per line")
                }
            }
        case .ask: PaneHeader(title: "Ask Your Library") {}
        case .reading: PaneHeader(title: "Reading List") {}
        case .map: PaneHeader(title: "Map of Works") {}
        case .synthesis: PaneHeader(title: "Synthesis") {}
        default: EmptyView()
        }
    }
}

struct WideColumn: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var drafts = Drafts.shared
    var body: some View {
        switch model.section {
        case .settings:
            SettingsRoot(lib: lib, model: model)
        case .dashboard:
            DashboardView(lib: lib, model: model)
        case .drafts:
            PaneSplit(key: "drafts", fraction: 0.2, minLeading: 220, minTrailing: 520) {
                VStack(spacing: 0) {
                    PaneHeader(title: "Drafts") {
                        Button { drafts.newDraft() } label: { Label("New Draft", systemImage: "square.and.pencil").labelStyle(.iconOnly) }
                            .buttonStyle(.borderless).help("New draft (Markdown file)")
                        Button { drafts.importDocument() } label: { Label("Import", systemImage: "square.and.arrow.down.on.square").labelStyle(.iconOnly) }
                            .buttonStyle(.borderless)
                            .help("Import a paper started elsewhere: Word, RTF, OpenDocument, Markdown or text. Your file is not changed.")
                    }
                    DraftList(drafts: drafts)
                }
            } trailing: {
                DraftDetail(drafts: drafts, lib: lib).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        default:
            VStack(spacing: 0) {
                MatrixHeader(study: Study.shared, lib: lib)
                Divider()
                MatrixTable(study: Study.shared, lib: lib)
            }
            .navigationTitle("Literature Matrix")
        }
    }
}

struct IndexStatus: View {
    @ObservedObject var lib: Library
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if lib.indexing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(lib.progressTotal > 0 ? "Reading \(lib.progressDone) of \(lib.progressTotal)" : "Checking library…")
                }
                if lib.progressTotal > 0 {
                    ProgressView(value: Double(lib.progressDone), total: Double(max(lib.progressTotal, 1)))
                }
            } else {
                Text("\(lib.docs.count) documents · \(lib.passageCount.formatted()) passages")
                HStack(spacing: 4) {
                    Text(lib.lastUpdated.map { "\(lib.lastSummary), \($0.formatted(date: .omitted, time: .shortened))" } ?? lib.lastSummary)
                        .foregroundStyle(Appearance.shared.muted).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { lib.startIndexing() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Update the index now")
                }
            }
            if let p = lib.problem { Text(p).foregroundStyle(Appearance.shared.danger) }
        }
        .font(.caption)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Appearance.shared.styled ? Appearance.shared.palette.card : Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Appearance.shared.line))
    }
}

// MARK: - Middle column

struct ContentColumn: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel

    var body: some View {
        Group {
            switch model.section {
            case .search: EmptyView()   // SearchRoom
            case .all: DocList(lib: lib, model: model, docs: lib.docs, title: "All Documents")
            case .papers: DocList(lib: lib, model: model, docs: lib.docs.filter { !$0.isNote }, title: "Papers")
            case .notes: DocList(lib: lib, model: model, docs: lib.docs.filter { $0.isNote }, title: "Notes")
            case .highlights: HighlightList(lib: lib, model: model)
            case .copied: CopiedList(lib: lib, model: model)
            case .drafts: DraftList(drafts: Drafts.shared)
            case .ask: AskList(ai: Assistant.shared, lib: lib)
            case .reading: ReadingList(study: Study.shared, lib: lib)
            case .matrix: MatrixSidebar(study: Study.shared, lib: lib)
            case .map: MapSidebar(lib: lib, model: model)
            case .synthesis: SynthesisSidebar(lib: lib)
            case .settings, .dashboard: EmptyView()
            }
        }
    }
}

struct PassageRow: View {
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    let hit: Hit
    var showTitle = true
    var query = ""

    var marked: AttributedString { markedPassage(hit.text, query: query, bold: look.ui(14, .bold)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showTitle {
                HStack(spacing: 6) {
                    KindIcon(kind: hit.kind, isNote: lib.isNote(hit))
                    Text(hit.title).font(look.ui(13, .semibold)).lineLimit(1)
                }
            }
            if hit.kind == "table" {
                Text(hit.text).font(.system(size: 11.5, design: .monospaced)).lineLimit(look.compact ? 4 : 7).foregroundStyle(.primary.opacity(0.9))
                Label("Table read from the page image. Check it against the PDF before you quote it.", systemImage: "tablecells")
                    .font(look.ui(11.5)).foregroundStyle(.orange)
            } else {
                Text(marked).font(look.ui(14)).lineSpacing(look.leading * 0.6).foregroundStyle(.primary.opacity(0.9)).lineLimit(look.compact ? 2 : 3)
            }
            if let c = hit.comment {
                Label(c, systemImage: "text.bubble").font(look.ui(12)).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(lib.isNote(hit) ? "Your note" : lib.citation(hit))
                .font(look.ui(11.5)).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))
        }
        .padding(.vertical, look.rowPadding)
    }
}

struct KindIcon: View {
    let kind: String
    let isNote: Bool
    var body: some View {
        if isNote { Image(systemName: "note.text").foregroundStyle(.orange) }
        else if kind == "highlight" { Image(systemName: "highlighter").foregroundStyle(Appearance.shared.highlight) }
        else if kind == "comment" { Image(systemName: "text.bubble").foregroundStyle(.orange) }
        else if kind == "table" { Image(systemName: "tablecells").foregroundStyle(.orange) }
        else { Image(systemName: "doc.richtext").foregroundStyle(.secondary) }
    }
}

struct DocList: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    let docs: [DocRow]
    let title: String
    @State private var filter = ""

    var shown: [DocRow] {
        let f = filter.lowercased()
        return f.isEmpty ? docs : docs.filter { ($0.title + " " + $0.byline).lowercased().contains(f) }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Filter by title or author", text: $filter)
                .textFieldStyle(.roundedBorder).padding(10)
            if docs.isEmpty {
                ContentUnavailableView {
                    Label(title == "Notes" ? "No notes yet" : "No documents yet", systemImage: title == "Notes" ? "note.text" : "books.vertical")
                } description: {
                    Text(title == "Notes" ? "Choose a notes folder in Settings. Word, RTF, Markdown and text files are read."
                                          : "Add your Zotero library or a folder of PDFs in Settings.")
                } actions: {
                    Button("Open Settings") { AppController.shared?.showSettings() }
                    if !lib.hasSources { Button("Try the Sample Library") { SampleLibrary.install(lib: lib) } }
                }
            } else {
                ScrollViewReader { proxy in
                List(shown, selection: $model.selectedDoc) { d in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: d.isNote ? "note.text" : (d.source == "zotero" ? "books.vertical" : "doc.richtext"))
                            .foregroundStyle(d.isNote ? .orange : .secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(d.title).font(.headline).lineLimit(2)
                            if !d.byline.isEmpty { Text(d.byline).font(.subheadline).foregroundStyle(.secondary) }
                            HStack(spacing: 10) {
                                Label("\(d.passages)", systemImage: "text.alignleft")
                                if d.annotations > 0 { Label("\(d.annotations)", systemImage: "highlighter") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4).tag(d.id).id(d.id)
                }
                .listStyle(.inset)
                // a document chosen from outside the list (a passage:// link) is scrolled into view
                .onAppear {   // after the first layout, or the list ignores the request
                    if let id = model.selectedDoc { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { proxy.scrollTo(id, anchor: .center) } }
                }
                .onChange(of: model.selectedDoc) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
        }
        .navigationTitle(title)
        .navigationSubtitle("\(docs.count) documents")
    }
}

struct HighlightList: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var chapters = Chapters.shared
    @State private var translateText = ""
    @State private var translating = false

    var body: some View {
        Group {
            if lib.annotations.isEmpty {
                ContentUnavailableView("No highlights yet", systemImage: "highlighter",
                                       description: Text("Highlights and comments you make in Zotero or in your PDFs appear here, ready to cite."))
            } else {
                VStack(spacing: 0) {
                    ChapterBar(lib: lib, model: model)
                    Divider()
                    List(selection: $model.selectedHit) {
                        ForEach(groups, id: \.0) { title, hits in
                            SwiftUI.Section(title) {
                                ForEach(hits) { h in
                                    HStack(alignment: .top, spacing: 8) {
                                        RoundedRectangle(cornerRadius: 2).fill(Appearance.shared.highlight.opacity(0.8)).frame(width: 4)
                                        VStack(alignment: .leading, spacing: 3) {
                                            PassageRow(lib: lib, hit: h, showTitle: false)
                                            DigestBlock(hit: h, lib: lib)
                                            if let c = chapters.book.chapter(of: h) {
                                                Label(c.name, systemImage: "bookmark.fill").font(.caption).foregroundStyle(Appearance.shared.accent)
                                            }
                                        }
                                    }
                                    .tag(h.id)
                                    .contextMenu {
                                        ReadOnDeviceMenu(hit: h, lib: lib)
                                        Button { translateText = h.text; translating = true } label: { Label("Translate on this Mac", systemImage: "translate") }
                                        Divider(); FileUnderMenu(hit: h)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
        .modifier(TranslateSheet(isPresented: $translating, text: translateText))
        .navigationTitle("Highlights")
        .navigationSubtitle("\(lib.annotations.count) highlights and comments")
    }

    var groups: [(String, [Hit])] {
        var order: [String] = []
        var map: [String: [Hit]] = [:]
        for h in chapters.shown(lib.annotations) {
            if map[h.title] == nil { order.append(h.title) }
            map[h.title, default: []].append(h)
        }
        return order.map { ($0, map[$0]!) }
    }
}

struct CopiedList: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel

    var body: some View {
        Group {
            if lib.history.isEmpty {
                ContentUnavailableView("Nothing copied yet", systemImage: "doc.on.clipboard",
                                       description: Text("Every quote and citation you copy is kept here, so you can check your reference list later."))
            } else {
                List(lib.history, selection: $model.selectedCopy) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.text).font(.callout).lineLimit(3)
                        HStack {
                            Text(r.title).lineLimit(1)
                            Spacer()
                            Text(r.date, style: .relative) + Text(" ago")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4).tag(r.id)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Copied")
        .navigationSubtitle("\(lib.history.count) items")
    }

    static func copyAllCitations(lib: Library, model: MainModel) {
        var seen = Set<String>(), lines: [String] = []
        for r in lib.history.reversed() where !seen.contains(r.title) && r.citation != "your note" {
            seen.insert(r.title); lines.append("\(r.title)  \(r.citation)")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        model.show(flash: "\(lines.count) sources copied")
    }
}

// MARK: - Detail

struct DetailColumn: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel

    var body: some View {
        Group {
            switch model.section {
            case .search, .highlights: EmptyView()   // SearchRoom and HighlightRoom
            case .all, .papers, .notes:
                if let d = lib.docs.first(where: { $0.id == model.selectedDoc }) { DocDetail(lib: lib, model: model, doc: d) }
                else { placeholder("Select a document", "") }
            case .copied:
                if let r = lib.history.first(where: { $0.id == model.selectedCopy }) { CopyDetail(lib: lib, model: model, record: r) }
                else { placeholder("Select a copied item", "") }
            case .drafts:
                DraftDetail(drafts: Drafts.shared, lib: lib)
            case .ask:
                AskDetail(ai: Assistant.shared, lib: lib)
            case .reading:
                ReadingDetail(study: Study.shared, lib: lib)
            case .matrix:
                MatrixTable(study: Study.shared, lib: lib)
            case .map: MapCanvas(lib: lib, model: model)
            case .synthesis: SynthesisView(lib: lib, model: model)
            case .dashboard: DashboardView(lib: lib, model: model)
            case .settings:
                SettingsRoot(lib: lib, model: model)
            }
        }
    }

    func placeholder(_ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: "doc.text.magnifyingglass", description: Text(text))
    }
}

struct DocDetail: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    let doc: DocRow

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(doc.title).font(.title3.weight(.semibold)).lineLimit(3)
                    if !doc.byline.isEmpty { Text(doc.byline).foregroundStyle(.secondary) }
                    HStack(spacing: 14) {
                        Label("\(doc.passages) passages", systemImage: "text.alignleft")
                        if doc.annotations > 0 { Label("\(doc.annotations) highlights", systemImage: "highlighter") }
                        Label(doc.source == "zotero" ? "Zotero" : (doc.isNote ? "Notes folder" : "PDF folder"), systemImage: "folder")
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    if !doc.isNote {
                        HStack(spacing: 6) {
                            if !doc.citekey.isEmpty {
                                Button {
                                    LiteratureNotes.shared.write(doc, lib: lib) { LiteratureNotes.report($0, model: model) }
                                } label: { Label("Literature Note", systemImage: "note.text.badge.plus") }
                                    .help("Write or update this paper's note in your notes folder (an Obsidian vault): reference, links, reading status, matrix and highlights")
                            }
                            Button {
                                model.show(flash: lib.copyCitation(doc))
                            } label: { Label("Copy Citation", systemImage: "text.badge.checkmark") }
                        }
                    }
                    HStack {
                        if !doc.isNote && !doc.citekey.isEmpty {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(PassageLink.open(key: doc.citekey).absoluteString, forType: .string)
                                model.show(flash: "Link copied")
                            } label: { Image(systemName: "link") }
                                .help("Copy a passage:// link to this paper, for Obsidian, Word, Calendar or Shortcuts")
                        }
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: doc.path)) } label: { Image(systemName: "arrow.up.forward.app") }
                            .help("Open in the default app")
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: doc.path)]) } label: { Image(systemName: "folder") }
                            .help("Show in Finder")
                    }
                }
            }
            .padding(16)
            if !doc.isNote { ReferenceGapBar(lib: lib, model: model, doc: doc) }
            Divider()
            if doc.path.lowercased().hasSuffix(".pdf") {
                PDFKitView(path: doc.path, pageIndex: model.docPage ?? 0, passage: nil)
            } else {
                NoteText(lib: lib, path: doc.path, focus: nil)
            }
        }
    }
}

struct CopyDetail: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    let record: CopyRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(record.title).font(.title3.weight(.semibold))
                Text("Copied \(record.date.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                Text(record.text).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
                HStack {
                    Button { lib.copyAgain(record); model.show(flash: "Copied again") } label: { Label("Copy Again", systemImage: "doc.on.doc") }
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: record.path)) } label: { Label("Open Source", systemImage: "arrow.up.forward.app") }
                }
            }
            .padding(16)
            Divider()
            if record.path.lowercased().hasSuffix(".pdf") {
                PDFKitView(path: record.path, pageIndex: record.pageIndex, passage: nil)
            } else { Spacer() }
        }
    }
}

/// A note's full text, read from the index, with the matching passage marked.
struct NoteText: View {
    @ObservedObject var lib: Library
    let path: String
    let focus: String?
    @State private var paragraphs = [Hit]()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(paragraphs) { p in
                        Text(p.text).font(Appearance.shared.reading(15)).lineSpacing(Appearance.shared.leading)
                            .foregroundStyle(Appearance.shared.readingText).textSelection(.enabled)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.text == focus ? Appearance.shared.highlight.opacity(0.25) : .clear))
                            .id(p.id)
                    }
                }
                .padding(20).frame(maxWidth: 720, alignment: .leading)
            }
            .background(Appearance.shared.readingBG)
            .onAppear { load(proxy) }
            .onChange(of: path) { _, _ in load(proxy) }
            .onChange(of: focus) { _, _ in load(proxy) }
        }
    }

    func load(_ proxy: ScrollViewProxy) {
        guard let d = lib.docs.first(where: { $0.path == path }) else { return }
        lib.passages(of: d) { ps in
            paragraphs = ps
            if let f = ps.first(where: { $0.text == focus }) {
                DispatchQueue.main.async { withAnimation { proxy.scrollTo(f.id, anchor: .center) } }
            }
        }
    }
}

// MARK: - PDF

struct PDFKitView: NSViewRepresentable {
    let path: String
    let pageIndex: Int?
    let passage: String?
    var surface: ReadingSurface = Appearance.shared.effectiveSurface

    final class Coordinator { var path = ""; var key = ""; var surface: ReadingSurface? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> TintedPDFContainer { TintedPDFContainer(frame: .zero) }

    func updateNSView(_ box: TintedPDFContainer, context: Context) {
        let c = context.coordinator, v = box.pdf
        if c.surface != surface { box.apply(surface); c.surface = surface }
        if c.path != path {
            let doc = PDFDocument(url: URL(fileURLWithPath: path))
            // The reader only shows the paper. PDFKit's own note bubbles open an empty box that cannot be typed in here,
            // so they are dropped from this in-memory copy; the file is never written, and comments show in Passage's panel.
            if let doc {
                for i in 0..<doc.pageCount {
                    guard let pg = doc.page(at: i) else { continue }
                    for an in pg.annotations {
                        if an.type == "Popup" || an.type == "Text" { pg.removeAnnotation(an); continue }
                        if an.popup != nil { an.popup = nil }
                        if an.type == "Highlight" || an.type == "Underline" || an.type == "StrikeOut" { an.contents = nil }
                    }
                }
            }
            v.document = doc
            c.path = path; c.key = ""
        }
        let key = "\(pageIndex ?? -1)|\(passage?.prefix(60) ?? "")"
        guard key != c.key, let doc = v.document else { return }
        c.key = key
        let page = doc.page(at: max(0, min(doc.pageCount - 1, pageIndex ?? 0)))
        if let page, let passage, let sel = PassageLocator.selection(on: page, for: passage) {
            sel.color = NSColor.systemYellow.withAlphaComponent(0.5)
            v.highlightedSelections = [sel]
            // show the lines before the passage too (up to the top of the page), so the quote is read in its paragraph
            let mark = sel.bounds(for: page), sheet = page.bounds(for: v.displayBox)
            let top = min(sheet.maxY, mark.maxY + 170)
            let lead = CGRect(x: sheet.minX, y: mark.minY, width: sheet.width, height: max(top - mark.minY, 1))
            // only on upright pages and for passages that fit the pane with their lead-in; otherwise go to the passage itself
            let plain = mark.isEmpty || page.rotation % 360 != 0 || lead.height > 420
            DispatchQueue.main.async { if plain { v.go(to: sel) } else { v.go(to: lead, on: page) } }
        } else {
            v.highlightedSelections = nil
            if let page { DispatchQueue.main.async { v.go(to: page) } }
        }
    }
}

// MARK: - Settings

enum SettingsCategory: String, CaseIterable, Identifiable {
    case library, citations, ai, privacy, appearance, quickSearch, index, updates, about
    static var shown: [SettingsCategory] {
        #if APPSTORE
        return allCases.filter { $0 != .updates }
        #else
        return allCases
        #endif
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: return "Library"
        case .citations: return "Citations"
        case .ai: return "AI Helper"
        case .privacy: return "Privacy"
        case .appearance: return "Appearance"
        case .quickSearch: return "Quick Search"
        case .index: return "Index"
        case .updates: return "Updates"
        case .about: return "About"
        }
    }
    var icon: String {
        switch self {
        case .library: return "books.vertical"
        case .citations: return "quote.bubble"
        case .ai: return "sparkles"
        case .privacy: return "hand.raised"
        case .appearance: return "circle.lefthalf.filled"
        case .quickSearch: return "command"
        case .index: return "internaldrive"
        case .updates: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}


/// Narrows results to a range of publication years (notes are never filtered out by year).
struct YearFilterMenu: View {
    @ObservedObject var model: MainModel
    @ObservedObject var lib = Library.shared
    @ObservedObject var look = Appearance.shared

    var years: [Int] {
        Array(Set(lib.docs.compactMap { $0.year.flatMap { Int($0.prefix(4)) } })).sorted()
    }
    var label: String {
        switch (model.fromYear, model.toYear) {
        case (nil, nil): return "Any year"
        case (let f?, nil): return "\(f) or later"
        case (nil, let t?): return "up to \(t)"
        case (let f?, let t?): return f == t ? "\(f)" : "\(f)\u{2013}\(t)"
        }
    }

    var body: some View {
        Menu {
            Button("Any year") { model.fromYear = nil; model.toYear = nil }
            if let lo = years.first, let hi = years.last {
                Divider()
                let now = Calendar.current.component(.year, from: Date())
                Button("Last 5 years") { model.fromYear = now - 5; model.toYear = nil }
                Button("Last 10 years") { model.fromYear = now - 10; model.toYear = nil }
                Menu("From") { ForEach(years.reversed(), id: \.self) { y in Button(String(y)) { model.fromYear = y } } }
                Menu("Up to") { ForEach(years.reversed(), id: \.self) { y in Button(String(y)) { model.toYear = y } } }
                Text("Library: \(lo)\u{2013}\(hi)")
            }
        } label: {
            HStack(spacing: 6) {
                Text(label).font(look.ui(14, .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10 * look.scale, weight: .semibold))
            }
            .foregroundStyle(model.hitFilter.fromYear != nil || model.hitFilter.toYear != nil ? look.accent : look.muted)
            .padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Show only passages from works published in these years")
    }
}


/// The text around the selected passage and the highlights on its page, so a quote can be checked in context
/// before it is pasted. Shown folded away when there is nothing around it.
struct ContextBlock: View {
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    let hit: Hit
    @State private var context: PassageContext?
    @State private var open = false

    var body: some View {
        Group {
            if let c = context, !c.isEmpty {
                DisclosureGroup(isExpanded: $open) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let b = c.before { row("Before", b.text, b.pageLabel) }
                        if let a = c.after { row("After", a.text, a.pageLabel) }
                        ForEach(c.marks, id: \.chunkID) { m in
                            row(m.kind == "comment" ? "Your comment, same page" : "Your highlight, same page",
                                m.text + (m.comment.map { "  \u{2014} " + $0 } ?? ""), m.pageLabel)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Label("In context", systemImage: "text.alignleft").font(look.ui(12.5, .semibold))
                }
            }
        }
        .task(id: hit.chunkID) { open = false; lib.context(of: hit) { context = $0 } }
    }

    func row(_ title: String, _ text: String, _ page: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([title, page.map { "p. \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")).font(look.ui(11, .semibold)).foregroundStyle(.secondary)
            Text(text).font(look.reading(14)).lineSpacing(look.leading).textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading)
        }
    }
}


/// System translation popover (macOS 14.4 and later). Runs on this Mac once the language is downloaded.
struct TranslateSheet: ViewModifier {
    @Binding var isPresented: Bool
    let text: String
    func body(content: Content) -> some View {
        if #available(macOS 14.4, *) { content.translationPresentation(isPresented: $isPresented, text: text) } else { content }
    }
}
