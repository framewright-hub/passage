import SwiftUI
import AppKit

/// Find Online: missing reference details from Crossref, shown to the student before anything is kept.
final class ReferenceLookup: ObservableObject {
    static let shared = ReferenceLookup()

    /// true once the student agreed not to be asked before each lookup
    @Published var allowed: Bool {
        didSet {
            UserDefaults.standard.set(allowed, forKey: "crossref.allowed")
            if allowed { Consents.record("crossref.allowed") } else { Consents.revoke("crossref.allowed") }
        }
    }
    @Published var count = 0
    @Published var looking: Set<String> = []
    /// what was found, shown for the student to confirm
    @Published var proposal: Proposal?

    struct Proposal: Identifiable {
        var id: String { key }
        var key: String
        var found: RefMeta
        var changes: [(String, String, String)]
    }

    private init() {
        allowed = UserDefaults.standard.bool(forKey: "crossref.allowed")
        count = Crossref.load(supportDir: Library.shared.supportDir).count
    }

    /// Asks before the first lookup, says exactly what is sent, and can remember the answer.
    func ensureConsent() -> Bool {
        if allowed { return true }
        let a = NSAlert()
        a.messageText = "Look up this paper at Crossref?"
        a.informativeText = "Passage sends the paper's DOI, or its title, first author and year, to Crossref (api.crossref.org), the free registry behind DOIs. Nothing else from your library is sent, and no account or e-mail address. You see what was found before anything is kept, and your Zotero library and .bib files are never changed."
        a.addButton(withTitle: "Look Up")
        a.addButton(withTitle: "Cancel")
        a.showsSuppressionButton = true
        a.suppressionButton?.title = "Don't ask again"
        NSApp.activate()
        let ok = a.runModal() == .alertFirstButtonReturn
        if ok && a.suppressionButton?.state == .on { allowed = true }
        return ok
    }

    /// Looks the paper up; `done` gets a proposal, nil when Crossref has nothing to add, or the error.
    func find(_ key: String, lib: Library, done: @escaping (Result<Proposal?, Error>) -> Void) {
        guard let base = lib.refs[key], ensureConsent() else { return }
        Activity.shared.record(to: "Crossref", "details of one paper (\(base.doi != nil ? "its DOI" : "title, first author and year"))")
        looking.insert(key)
        Task {
            let result: Result<Proposal?, Error>
            do {
                let found = try await Crossref.lookup(base)
                let changes = Crossref.changes(base, Crossref.fill(base, from: found))
                result = .success(changes.isEmpty ? nil : Proposal(key: key, found: found, changes: changes))
            } catch { result = .failure(error) }
            await MainActor.run { self.looking.remove(key); done(result) }
        }
    }

    /// Find Online: the lookup, then the preview, a short note, or why nothing was found.
    func propose(_ key: String, lib: Library, model: MainModel) {
        find(key, lib: lib) { result in
            switch result {
            case .success(let p?): self.proposal = p
            case .success(nil): model.show(flash: "Crossref has nothing to add")
            case .failure(let e): Self.alert("Nothing was found", e.localizedDescription)
            }
        }
    }

    func keep(_ p: Proposal, lib: Library) throws {
        var c = Crossref.load(supportDir: lib.supportDir)
        c[p.key] = p.found
        try Crossref.save(c, supportDir: lib.supportDir)
        count = c.count
        lib.reloadReferences()
    }

    func removeAll(lib: Library) {
        try? FileManager.default.removeItem(at: Crossref.fileURL(supportDir: lib.supportDir))
        count = 0
        lib.reloadReferences()
    }

    static func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        if let w = NSApp.keyWindow { a.beginSheetModal(for: w) } else { a.runModal() }
    }
}

/// The line under a paper's title when its reference is incomplete, with Find Online.
struct ReferenceGapBar: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var lookup = ReferenceLookup.shared
    let doc: DocRow

    var body: some View {
        if let r = lib.refs[doc.citekey], case let gaps = References.gaps(r), !gaps.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(r.source == "index" ? "Only the name and year from the PDF are known for the reference list."
                                         : "Missing for the reference list: " + gaps.joined(separator: ", ") + ".")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if lookup.looking.contains(doc.citekey) { ProgressView().controlSize(.small) }
                Button("Find Online\u{2026}") { lookup.propose(doc.citekey, lib: lib, model: model) }
                    .disabled(lookup.looking.contains(doc.citekey))
                    .help("Look up the missing details at Crossref. You see them before anything is kept.")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color.orange.opacity(0.08))
            .sheet(item: $lookup.proposal) { (p: ReferenceLookup.Proposal) in ProposalSheet(proposal: p, lib: lib, model: model) }
        }
    }
}

struct ProposalSheet: View {
    let proposal: ReferenceLookup.Proposal
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Found at Crossref").font(.title3.weight(.semibold))
            Text(proposal.found.title + (proposal.found.year.map { " (\($0))" } ?? ""))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("").gridColumnAlignment(.trailing)
                    Text("Now").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("After").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(proposal.changes, id: \.0) { field, now, after in
                    GridRow {
                        Text(field).font(.callout.weight(.medium))
                        Text(now).font(.callout).foregroundStyle(.secondary).frame(maxWidth: 230, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(after).font(.callout).frame(maxWidth: 300, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Only empty fields are filled. Your Zotero library and .bib files stay as they are; the details are kept in Passage and can be removed in Settings, Library.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add These Details") {
                    do { try ReferenceLookup.shared.keep(proposal, lib: lib); model.show(flash: "Reference details added") }
                    catch { ReferenceLookup.alert("The details could not be saved", error.localizedDescription) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 640)
    }
}
