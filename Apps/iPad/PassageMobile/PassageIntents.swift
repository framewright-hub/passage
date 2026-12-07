import AppIntents
import Foundation

/// Shortcuts and Siri. Find in Passage opens the app on a search; Quote from Passage returns the best passage
/// with its citation without opening the app, for a shortcut (from the share sheet, a text selection, a note).

/// A search handed to the app by Find in Passage, taken when the window shows.
enum IntentInbox {
    private static let key = "intent.query"
    static func put(_ q: String) {
        UserDefaults.standard.set(q, forKey: key)
        NotificationCenter.default.post(name: .passageSearchRequest, object: nil)
    }
    static func take() -> String? {
        guard let q = UserDefaults.standard.string(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        return q
    }
}

extension Notification.Name {
    static let passageSearchRequest = Notification.Name("PassageSearchRequest")
}

struct FindInPassageIntent: AppIntent {
    static let title: LocalizedStringResource = "Find in Passage"
    static let description = IntentDescription("Opens Passage and searches your library for a passage described in your own words.")
    static let openAppWhenRun = true

    @Parameter(title: "Description", requestValueDialog: "What do you remember of the passage?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.put(String(text.prefix(500)))
        return .result()
    }
}

struct QuoteFromPassageIntent: AppIntent {
    static let title: LocalizedStringResource = "Quote from Passage"
    static let description = IntentDescription("Finds the best passage in your library and returns it as a quote with its citation, in the citation style chosen in Passage.")

    @Parameter(title: "Description", requestValueDialog: "What do you remember of the passage?")
    var text: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let q = text
        guard let hit = await Task.detached(operation: { MobileLibrary.quickSearch(q) }).value else {
            return .result(value: "", dialog: "Passage found nothing for this. Open Passage to check that your library has been read.")
        }
        let quote = await MainActor.run { MobileLibrary.text(hit, mode: .quote) }
        return .result(value: quote, dialog: IntentDialog(stringLiteral: quote))
    }
}

struct PassageShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindInPassageIntent(), phrases: ["Find in \(.applicationName)", "Search \(.applicationName)"],
                    shortTitle: "Find in Passage", systemImageName: "magnifyingglass")
        AppShortcut(intent: QuoteFromPassageIntent(), phrases: ["Quote from \(.applicationName)"],
                    shortTitle: "Quote from Passage", systemImageName: "text.quote")
    }
}
