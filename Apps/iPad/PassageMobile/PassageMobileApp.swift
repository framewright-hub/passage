import SwiftUI

@main
struct PassageMobileApp: App {
    @StateObject private var library = MobileLibrary()
    @StateObject private var model = SearchModel()
    @StateObject private var look = MobileAppearance.shared

    init() {
        #if canImport(UIKit)
        // Study Desk: titles in the serif (New York), as the brand's Source Serif 4 is not bundled
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(34, .semibold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(17, .semibold)]
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if library.hasLibrary { RootView() } else { SetupView() }
            }
            .environmentObject(library)
            .environmentObject(model)
            .environmentObject(look)
            .environmentObject(library.study)
            .environmentObject(library.drafts)
            .environmentObject(library.tasks)
            .environmentObject(library.assistant)
            .environmentObject(library.lookup)
            .modifier(SchemeTint(look: look))
            .preferredColorScheme(look.colorScheme)
            .onAppear { if library.hasLibrary { library.update() } }
            .onOpenURL { url in model.handle(url, library: library) }
            .onReceive(NotificationCenter.default.publisher(for: .passageSearchRequest)) { _ in model.takeIntentQuery() }
            .onChange(of: library.docs) { _, _ in model.openPendingLink(library: library) }
            .onAppear { model.takeIntentQuery() }
        }
    }
}

/// The tint follows light and dark: indigo on paper, a lighter indigo at night so links and switches read.
struct SchemeTint: ViewModifier {
    @ObservedObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.tint(look.accentText(scheme)) }
}

enum AppSection: String, Hashable, CaseIterable, Identifiable {
    case dashboard, search, all, papers, notes, reading, matrix, highlights, copied, drafts, ask, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dashboard: return "Today"
        case .search: return "Search"
        case .reading: return "Reading List"
        case .matrix: return "Literature Matrix"
        case .all: return "All Documents"
        case .papers: return "Papers"
        case .notes: return "Notes"
        case .highlights: return "Highlights"
        case .copied: return "Copied"
        case .drafts: return "Drafts"
        case .ask: return "Ask Your Library"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: return "sun.max"
        case .search: return "magnifyingglass"
        case .reading: return "calendar"
        case .matrix: return "tablecells"
        case .all: return "books.vertical"
        case .papers: return "doc.text"
        case .notes: return "note.text"
        case .highlights: return "highlighter"
        case .copied: return "doc.on.doc"
        case .drafts: return "square.and.pencil"
        case .ask: return "bubble.left.and.text.bubble.right"
        case .settings: return "gearshape"
        }
    }
}

/// What the main window shows: section, query, results and the chosen passage.
@MainActor
final class SearchModel: ObservableObject {
    @Published var section: AppSection = .dashboard
    @Published var query = ""
    @Published var filter = "all"
    @Published private(set) var results: [Hit] = []
    @Published private(set) var searched = false
    @Published var selected: Int64?
    /// The document chosen in All Documents, Papers or Notes.
    @Published var selectedDoc: Int64?
    /// The page shown in the detail column when Settings is open.
    @Published var settingsPage: SettingsPageID = .appearance
    /// The page a passage://open link named, as printed on the page; nil opens the first page.
    @Published var docPage: String?
    /// A passage://open link that came before the library was read; opened when the documents are there.
    private var pendingOpen: (key: String, page: String?)?
    /// Which column a compact window (Slide Over, narrow Split View) shows.
    @Published var compactColumn: NavigationSplitViewColumn = .content
    @Published var toast: String?
    private var generation = 0

    var selectedHit: Hit? { results.first { $0.chunkID == selected } }

    /// Runs the current query; only the latest query's results are kept.
    func run(on library: MobileLibrary) async {
        generation += 1
        let mine = generation, q = query, f = filter
        guard let hits = await library.search(q, filter: f), mine == generation else { return }
        results = hits
        searched = !q.trimmingCharacters(in: .whitespaces).isEmpty
        if !hits.contains(where: { $0.chunkID == selected }) { selected = hits.first?.chunkID }
    }

    func open(_ s: AppSection) {
        section = s
        selectedDoc = nil
        if s == .settings { settingsPage = .appearance }
        if s == .highlights { filter = "highlights" } else if s == .search && filter == "highlights" { filter = "all" }
        // Today stands in a split view of two columns (sidebar and detail), so a compact window shows it as the
        // detail; with .content it stayed on the sidebar (narrow window, simulator, 7.12.2026).
        compactColumn = s == .dashboard ? .detail : .content
    }

    func choose(_ h: Hit) { selected = h.chunkID; compactColumn = .detail }
    func choose(_ d: DocRow) { selectedDoc = d.id; docPage = nil; compactColumn = .detail }

    /// passage:// links (spec/links.md): open a paper on a page, run a search. A link never names a file,
    /// deletes or sends anything.
    func handle(_ url: URL, library: MobileLibrary) {
        switch PassageLink.parse(url) {
        case .search(let q):
            open(.search); query = q
        case .open(let key, let page):
            pendingOpen = (key, page)
            openPendingLink(library: library)
        case .addReading(let key, let due):
            guard let d = library.docs.first(where: { $0.citekey == key && !$0.isNote }) else {
                show("This paper is not in your library."); return
            }
            library.study.addReading(key, due: due, title: d.title)
            section = .reading; selectedDoc = d.id; compactColumn = .detail
            // say the date, as the Mac does: a link from a web page may have changed it
            show(due.map { "On your reading list, due \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "On your reading list")
        case nil:
            show("Passage does not understand this link.")
        }
    }

    func openPendingLink(library: MobileLibrary) {
        guard let p = pendingOpen, let d = library.docs.first(where: { $0.citekey == p.key }) else { return }
        pendingOpen = nil
        section = d.isNote ? .notes : .all
        selectedDoc = d.id
        docPage = p.page
        compactColumn = .detail
    }

    /// A search sent by the Find in Passage action in Shortcuts or Siri.
    func takeIntentQuery() {
        guard let q = IntentInbox.take() else { return }
        open(.search); query = q
    }

    func show(_ message: String) {
        toast = message
        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); if toast == message { toast = nil } }
    }
}
