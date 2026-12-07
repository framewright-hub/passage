import Foundation

/// Find Online on the iPad: missing reference details from Crossref, shown to the student before anything is kept.
/// The same rules and the same file (`completed-references.json`, Crossref in PassageCore) as Passage on the Mac.
@MainActor
final class MobileLookup: ObservableObject {
    /// true once the student agreed not to be asked before each lookup (the Mac's key)
    @Published var allowed: Bool { didSet { UserDefaults.standard.set(allowed, forKey: "crossref.allowed") } }
    @Published var count = 0
    @Published var looking: Set<String> = []
    /// what was found, shown for the student to confirm
    @Published var proposal: Proposal?
    /// a paper waiting for the permission question
    @Published var asking: String?
    @Published var message: String?

    struct Proposal: Identifiable {
        var id: String { key }
        var key: String
        var found: RefMeta
        var changes: [(String, String, String)]
    }

    private let supportDir: URL
    /// the references as the library knows them now, and what to do once details were kept or removed
    var references: () -> [String: RefMeta] = { [:] }
    var changed: () -> Void = {}

    init(supportDir: URL) {
        self.supportDir = supportDir
        allowed = UserDefaults.standard.bool(forKey: "crossref.allowed")
        count = Crossref.load(supportDir: supportDir).count
    }

    static let consentText = "Passage sends the paper's DOI, or its title, first author and year, to Crossref (api.crossref.org), the free registry behind DOIs. Nothing else from your library is sent, and no account or e-mail address. You see what was found before anything is kept, and your .bib files are never changed."

    /// Find Online for one paper: asks first unless the student said not to.
    func start(_ key: String) {
        if allowed { run(key) } else { asking = key }
    }

    func answer(_ allow: Bool, always: Bool = false) {
        guard let key = asking else { return }
        asking = nil
        guard allow else { return }
        if always { allowed = true }
        run(key)
    }

    private func run(_ key: String) {
        guard let base = references()[key], !looking.contains(key) else { return }
        looking.insert(key)
        Task {
            do {
                let found = try await Crossref.lookup(base)
                let changes = Crossref.changes(base, Crossref.fill(base, from: found))
                if changes.isEmpty { message = "Crossref has nothing to add." }
                else { proposal = Proposal(key: key, found: found, changes: changes) }
            } catch {
                message = error.localizedDescription
            }
            looking.remove(key)
        }
    }

    func keep(_ p: Proposal) {
        var c = Crossref.load(supportDir: supportDir)
        c[p.key] = p.found
        do { try Crossref.save(c, supportDir: supportDir); count = c.count; changed(); message = "Reference details added." }
        catch { message = "The details could not be saved: \(error.localizedDescription)" }
        proposal = nil
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: Crossref.fileURL(supportDir: supportDir))
        count = 0
        changed()
    }
}
