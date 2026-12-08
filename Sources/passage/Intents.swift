import AppIntents
import Foundation

// Shortcuts, Siri and Spotlight actions. They use the same library, citation style and reading list as the
// window, and the actions that show something open the window through the passage:// links (see PassageLink).
// The metadata the system reads (Metadata.appintents) is made by scripts/build-app.sh with Xcode's
// appintentsmetadataprocessor; a build without Xcode still works, only without these actions.

extension Library {
    /// An action may start the app; it waits until the index has been read, at most `seconds`.
    func whenLoaded(timeout seconds: Double = 30) async -> Bool {
        let steps = Int(seconds * 10)
        for _ in 0..<steps {
            if await MainActor.run(body: { self.loaded }) { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await MainActor.run { self.loaded }
    }

    func search(_ query: String, limit: Int) async -> [Hit] {
        await withCheckedContinuation { c in
            DispatchQueue.main.async { self.search(query, limit: limit) { c.resume(returning: $0) } }
        }
    }
}

enum IntentLibrary {
    static let notReady = "Passage has not finished reading your library. Open Passage, wait until the index is ready and try again."

    static func ready() async throws {
        guard await Library.shared.whenLoaded() else { throw IntentProblem.message(notReady) }
    }

    /// Papers only: notes have no citation of their own.
    @MainActor static func papers() -> [DocRow] { Library.shared.docs.filter { !$0.isNote } }

    @MainActor static func entity(_ d: DocRow) -> PaperEntity {
        PaperEntity(id: d.citekey, title: d.title, citation: Library.shared.citation(d))
    }

    @MainActor static func doc(_ key: String) -> DocRow? {
        papers().first { $0.citekey == key } ?? papers().first { $0.citekey.caseInsensitiveCompare(key) == .orderedSame }
    }

    @MainActor static func open(_ url: URL) {
        guard let app = AppController.shared else { return }
        app.handleLink(url)
    }
}

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case message(String)
    var localizedStringResource: LocalizedStringResource {
        switch self { case .message(let m): return "\(m)" }
    }
}

// MARK: - Paper

struct PaperEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Paper"
    static let defaultQuery = PaperQuery()

    /// The citation key, as in passage:// links.
    let id: String
    let title: String
    let citation: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(citation)")
    }
}

struct PaperQuery: EntityStringQuery {
    func entities(for identifiers: [PaperEntity.ID]) async throws -> [PaperEntity] {
        try await IntentLibrary.ready()
        return await MainActor.run { identifiers.compactMap { IntentLibrary.doc($0).map(IntentLibrary.entity) } }
    }

    /// Title, author or citation key, every word in any order.
    func entities(matching string: String) async throws -> [PaperEntity] {
        try await IntentLibrary.ready()
        let words = string.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return await MainActor.run {
            IntentLibrary.papers().filter { d in
                let hay = "\(d.title) \(d.authors.joined(separator: " ")) \(d.citekey) \(d.year ?? "")".lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
            .prefix(30).map(IntentLibrary.entity)
        }
    }

    func suggestedEntities() async throws -> [PaperEntity] {
        try await IntentLibrary.ready()
        return await MainActor.run {
            IntentLibrary.papers().sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                .prefix(50).map(IntentLibrary.entity)
        }
    }
}

// MARK: - What a quote becomes

enum QuoteForm: String, AppEnum {
    case quote, citation, narrative
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Form"
    static let caseDisplayRepresentations: [QuoteForm: DisplayRepresentation] = [
        .quote: "Quote and citation",
        .citation: "Citation only",
        .narrative: "Narrative citation",
    ]
    var mode: Int { self == .quote ? 0 : self == .citation ? 1 : 2 }
}

// MARK: - Actions

struct FindInPassageIntent: AppIntent {
    static let title: LocalizedStringResource = "Find in Passage"
    static let description = IntentDescription("Opens Passage and searches your library for a passage described in your own words.")
    static let openAppWhenRun = true

    @Parameter(title: "Description", requestValueDialog: "What do you remember of the passage?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentLibrary.open(PassageLink.search(String(text.prefix(500))))
        return .result()
    }
}

struct QuoteFromPassageIntent: AppIntent {
    static let title: LocalizedStringResource = "Quote from Passage"
    static let description = IntentDescription("Finds the best passage in your library for a description and returns it with its citation, in the citation style chosen in Passage. Passage sends nothing; the shortcut decides where the result goes.")

    @Parameter(title: "Description", requestValueDialog: "What do you remember of the passage?")
    var text: String

    @Parameter(title: "Form", default: .quote)
    var form: QuoteForm

    @Parameter(title: "Also copy to the clipboard", default: false)
    var copy: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Quote from Passage: \(\.$text) as \(\.$form)") { \.$copy }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try await IntentLibrary.ready()
        let lib = Library.shared
        guard let hit = await lib.search(String(text.prefix(500)), limit: 1).first else {
            return .result(value: "", dialog: "Passage found nothing for this. Try describing it differently.")
        }
        let out = await MainActor.run { () -> String in
            if copy { lib.copy(hit, mode: form.mode) }
            return lib.clipboardText(hit, mode: form.mode)
        }
        return .result(value: out, dialog: IntentDialog(stringLiteral: out))
    }
}

struct CitePaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Cite Paper"
    static let description = IntentDescription("Returns the citation of a paper in your library, in the citation style chosen in Passage.")

    @Parameter(title: "Paper")
    var paper: PaperEntity

    @Parameter(title: "Also copy to the clipboard", default: false)
    var copy: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Cite \(\.$paper)") { \.$copy }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try await IntentLibrary.ready()
        let key = paper.id, copy = copy
        let out = await MainActor.run { () -> String? in
            guard let d = IntentLibrary.doc(key) else { return nil }
            if copy { Library.shared.copyCitation(d) }
            return Library.shared.citation(d)
        }
        guard let out else { throw IntentProblem.message("This paper is no longer in your library.") }
        return .result(value: out, dialog: IntentDialog(stringLiteral: out))
    }
}

struct AddToReadingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Reading List"
    static let description = IntentDescription("Puts a paper on your Passage reading list, with a due date if you give one.")

    @Parameter(title: "Paper")
    var paper: PaperEntity

    @Parameter(title: "Due")
    var due: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$paper) to the reading list, due \(\.$due)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await IntentLibrary.ready()
        let key = paper.id, due = due
        let title = await MainActor.run { () -> String? in
            guard let d = IntentLibrary.doc(key) else { return nil }
            let study = Study.shared
            if study.entry(d.citekey).status != "reading" { study.setStatus(d.citekey, "toRead") }
            if let due { study.setDue(d.citekey, due) }
            return d.title
        }
        guard let title else { throw IntentProblem.message("This paper is no longer in your library.") }
        let when = due.map { ", due \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return .result(dialog: IntentDialog(stringLiteral: "\u{201C}\(title)\u{201D} is on your reading list\(when)."))
    }
}

struct OpenPaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Paper"
    static let description = IntentDescription("Opens a paper in Passage, on a given page if you name one.")
    static let openAppWhenRun = true

    @Parameter(title: "Paper")
    var paper: PaperEntity

    @Parameter(title: "Page")
    var page: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$paper) on page \(\.$page)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentLibrary.open(PassageLink.open(key: paper.id, page: page?.trimmingCharacters(in: .whitespaces)))
        return .result()
    }
}

struct PassageShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindInPassageIntent(), phrases: ["Find in \(.applicationName)", "Search \(.applicationName)"],
                    shortTitle: "Find in Passage", systemImageName: "text.magnifyingglass")
        AppShortcut(intent: QuoteFromPassageIntent(), phrases: ["Quote from \(.applicationName)"],
                    shortTitle: "Quote from Passage", systemImageName: "text.quote")
        AppShortcut(intent: CitePaperIntent(), phrases: ["Cite a paper with \(.applicationName)", "Cite \(\.$paper) with \(.applicationName)"],
                    shortTitle: "Cite Paper", systemImageName: "text.badge.checkmark")
        AppShortcut(intent: AddToReadingListIntent(), phrases: ["Add a paper to my \(.applicationName) reading list",
                                                               "Add \(\.$paper) to my \(.applicationName) reading list"],
                    shortTitle: "Add to Reading List", systemImageName: "calendar.badge.plus")
        AppShortcut(intent: OpenPaperIntent(), phrases: ["Open a paper in \(.applicationName)", "Open \(\.$paper) in \(.applicationName)"],
                    shortTitle: "Open Paper", systemImageName: "doc.text")
    }
}
