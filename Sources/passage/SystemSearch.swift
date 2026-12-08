import AppKit
import Combine
import Carbon.HIToolbox
import CoreSpotlight
import UniformTypeIdentifiers

// Quick Search shortcut (configurable) and Passage's passages in macOS Spotlight (off by default).

/// The shortcut that opens Quick Search, saved in the app's settings.
final class QuickSearchKey: ObservableObject {
    static let shared = QuickSearchKey()
    @Published var spec: HotKeySpec { didSet { save(); AppController.shared?.registerHotKey() } }
    @Published var registerFailed = false

    private init() {
        if let d = UserDefaults.standard.data(forKey: "quickSearchKey"), let s = try? JSONDecoder().decode(HotKeySpec.self, from: d), s.isUsable {
            spec = s
        } else { spec = .controlOption }
    }
    private func save() { if let d = try? JSONEncoder().encode(spec) { UserDefaults.standard.set(d, forKey: "quickSearchKey") } }

    /// What macOS says about its own shortcuts. Read-only; not available inside the App Sandbox, where nothing is reported.
    static func symbolicHotKeys() -> [String: Any]? {
        CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
    }

    /// The name of the macOS shortcut that already uses the chosen keys, or nil.
    func conflict(for s: HotKeySpec) -> String? { s.conflict(symbolic: QuickSearchKey.symbolicHotKeys()) }

    func openShortcutSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!)
    }
}

/// Passages and highlights as items in macOS Spotlight. Items hold the title, authors, year and the passage text and
/// open the paper at its page through a passage:// link. Turning it off, or excluding a folder, removes them.
final class SpotlightIndex: ObservableObject {
    static let shared = SpotlightIndex()
    static let domain = "cloud.framewright.passage"
    static let defaultsKey = "spotlightIndex"
    private let index = CSSearchableIndex.default()
    private var bag = Set<AnyCancellable>()
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: Self.defaultsKey); enabled ? refresh() : clear() } }
    @Published var count = 0

    private init() { enabled = UserDefaults.standard.bool(forKey: Self.defaultsKey) }

    /// Keeps Spotlight in step with the library while the app runs.
    func start(lib: Library) {
        Publishers.CombineLatest(lib.$docs, lib.$annotations).debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in self?.refresh() }.store(in: &bag)
    }

    func refresh() {
        guard enabled else { return }
        let lib = Library.shared
        let docs = lib.docs, ann = lib.annotations
        var items: [CSSearchableItem] = []
        for d in docs where !d.isNote {
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = d.title
            a.authorNames = d.authors
            a.contentDescription = [d.byline, "\(d.passages) passages in Passage"].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            a.keywords = ["Passage", "paper"] + d.authors
            items.append(CSSearchableItem(uniqueIdentifier: PassageLink.open(key: d.citekey).absoluteString, domainIdentifier: Self.domain, attributeSet: a))
        }
        // highlights and comments: what the student marked is what they will look for
        for h in ann.prefix(8000) where !h.citekey.hasPrefix("note:") {
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = h.title
            a.textContent = h.text + (h.comment.map { " " + $0 } ?? "")
            a.contentDescription = String(h.text.prefix(220))
            a.authorNames = h.authors
            a.keywords = ["Passage", "highlight"]
            let page = h.pageLabel
            items.append(CSSearchableItem(uniqueIdentifier: PassageLink.open(key: h.citekey, page: page).absoluteString, domainIdentifier: Self.domain, attributeSet: a))
        }
        // replace everything so removed and excluded papers disappear
        index.deleteSearchableItems(withDomainIdentifiers: [Self.domain]) { [weak self] _ in
            self?.index.indexSearchableItems(items) { _ in
                DispatchQueue.main.async { self?.count = items.count }
            }
        }
    }

    func clear() {
        index.deleteSearchableItems(withDomainIdentifiers: [Self.domain]) { [weak self] _ in DispatchQueue.main.async { self?.count = 0 } }
    }
}
