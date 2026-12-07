import SwiftUI

@main
struct PassageMobileApp: App {
    @StateObject private var library = MobileLibrary()
    @StateObject private var model = SearchModel()
    @StateObject private var look = MobileAppearance.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if library.hasLibrary { RootView() } else { SetupView() }
            }
            .environmentObject(library)
            .environmentObject(model)
            .environmentObject(look)
            .tint(look.accent)
            .preferredColorScheme(look.colorScheme)
            .onAppear { if library.hasLibrary { library.update() } }
            .onOpenURL { url in
                // passage:// links: search and open work in the alpha; add-reading arrives with the reading list (M5)
                switch PassageLink.parse(url) {
                case .search(let q): model.section = .search; model.query = q
                case .open(let key, _): model.section = .search; model.query = key
                default: break
                }
            }
        }
    }
}

enum AppSection: String, Hashable, CaseIterable, Identifiable {
    case search, all, papers, notes, highlights, copied, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .search: return "Search"
        case .all: return "All Documents"
        case .papers: return "Papers"
        case .notes: return "Notes"
        case .highlights: return "Highlights"
        case .copied: return "Copied"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .all: return "books.vertical"
        case .papers: return "doc.text"
        case .notes: return "note.text"
        case .highlights: return "highlighter"
        case .copied: return "doc.on.doc"
        case .settings: return "gearshape"
        }
    }
}

/// What the main window shows: section, query, results and the chosen passage.
@MainActor
final class SearchModel: ObservableObject {
    @Published var section: AppSection = .search
    @Published var query = ""
    @Published var filter = "all"
    @Published private(set) var results: [Hit] = []
    @Published private(set) var searched = false
    @Published var selected: Int64?
    /// The document chosen in All Documents, Papers or Notes.
    @Published var selectedDoc: Int64?
    /// The page shown in the detail column when Settings is open.
    @Published var settingsPage: SettingsPageID = .appearance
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
        if s == .settings { compactColumn = .content; settingsPage = .appearance }
        if s == .highlights { filter = "highlights" } else if s == .search && filter == "highlights" { filter = "all" }
        compactColumn = .content
    }

    func choose(_ h: Hit) { selected = h.chunkID; compactColumn = .detail }
    func choose(_ d: DocRow) { selectedDoc = d.id; compactColumn = .detail }

    func show(_ message: String) {
        toast = message
        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); if toast == message { toast = nil } }
    }
}
