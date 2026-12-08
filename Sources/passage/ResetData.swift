import AppKit
import SwiftUI
import CoreSpotlight

/// Reset Data (0.11.0): start the dissertation from zero. Passage forgets every document and everything it learned from
/// them, and keeps its settings. Files of the student's own (PDFs, Zotero, notes, BibTeX) are never deleted: Passage
/// only stops reading them. Drafts go to the Trash, so they can still be taken back.
enum ResetData {
    /// What is gone and what stays, in the words shown before the reset.
    static let removes = """
    • Every document in the index, and the index itself (papers, notes, highlights read from them, tables)
    • The connections to your Zotero library, PDF folder, notes folder and BibTeX file (the files stay where they are)
    • Chapters, summaries and tags, the reading plan and matrix, the Copied history, Ask Your Library answers, completed references and the reminder "Worth another look" memory
    • The sample library, if it is installed, and everything it added
    • Your drafts (moved to the Trash, so you can take them back)
    • Reminders and calendar events Passage made, if they were switched on
    • Passages Passage added to Spotlight
    """
    static let keeps = "Stays: appearance, the Quick Search shortcut, citation style, AI helper choice and consents, voice search, table reading and the folders you excluded. Your own PDFs, Zotero library and notes are not touched."

    static var hasAnythingToReset: Bool {
        let lib = Library.shared
        return lib.hasSources || !lib.docs.isEmpty || !Drafts.shared.items.isEmpty || SampleLibrary.isInstalled
    }

    /// Two questions, in this order. Returns true when the reset was done.
    @MainActor @discardableResult
    static func askAndReset(lib: Library) -> Bool {
        let first = NSAlert()
        first.alertStyle = .warning
        first.messageText = "Reset all data and start from zero?"
        first.informativeText = "\(removes)\n\n\(keeps)\n\nThis cannot be undone, except for the drafts in the Trash."
        first.addButton(withTitle: "Continue…"); first.addButton(withTitle: "Cancel")
        guard first.runModal() == .alertFirstButtonReturn else { return false }

        let second = NSAlert()
        second.alertStyle = .critical
        second.messageText = "Are you sure?"
        second.informativeText = "Passage will forget all \(lib.docs.count.formatted()) documents and \(lib.annotations.count.formatted()) highlights it has read, and \(Drafts.shared.items.count) drafts will go to the Trash. Your settings stay. You can add your sources again afterwards."
        let go = second.addButton(withTitle: "Reset and Start From Zero")
        go.hasDestructiveAction = true
        second.addButton(withTitle: "Keep My Data")
        // the safe answer is the default, so a stray Return does not reset
        second.buttons[1].keyEquivalent = "\r"; second.buttons[0].keyEquivalent = ""
        guard second.runModal() == .alertFirstButtonReturn else { return false }
        perform(lib: lib)
        return true
    }

    @MainActor
    static func perform(lib: Library) {
        let d = UserDefaults.standard, fm = FileManager.default
        // reminders and events first: they need the sources and the reading plan that are about to go
        let cal = CalendarSync.shared
        if cal.remindersOn || cal.calendarOn { _ = cal.removeEverything() }

        // the sample and what it added
        try? fm.removeItem(at: SampleLibrary.installed)
        for k in ["sample.previousPDF", "sample.previousNotes", "sample.bookmark.pdfFolder", "sample.bookmark.notesFolder",
                  "sample.version", "sample.tourVisible", "sample.tourDone", "sample.studyKeys", "sample.draftsAdded",
                  "sample.chapterIDs", "sample.filedKeys", "sample.digestKeys"] { d.removeObject(forKey: k) }

        // sources: disconnect, never delete
        lib.pdfFolder = nil; lib.zoteroDir = nil; lib.notesFolder = nil; lib.bibFile = nil

        // drafts to the Trash
        for item in Drafts.shared.items { Drafts.shared.delete(item.url) }

        // what Passage learned
        Study.shared.entries = [:]
        Chapters.shared.book = ChapterBook(); Chapters.shared.selected = "all"
        Digests.shared.clear()
        Assistant.shared.clearHistory()
        lib.clearHistory()
        for k in ["resurface.day", "resurface.keys", "resurface.seen", "history", "ai.history"] { d.removeObject(forKey: k) }
        SpotlightIndex.shared.clear()

        // the index and the files beside it that describe it
        lib.resetIndex()
        for name in ["completed-references.json", "organize-pdf.json", "organize-notes.json"] {
            try? fm.removeItem(at: lib.supportDir.appendingPathComponent(name))
        }
        MapModel.shared.layout = PaperMap.Layout(nodes: [], edges: []); MapModel.shared.built = false; MapModel.shared.focus = nil
    }
}

struct ResetDataCard: View {
    @ObservedObject var lib: Library
    @ObservedObject var drafts = Drafts.shared
    @ObservedObject var calendar = CalendarSync.shared

    var body: some View {
        OptionCard(icon: "arrow.counterclockwise.circle", title: "Reset data",
                   subtitle: "Starts your work from zero: Passage forgets every document, note, highlight, chapter, reading plan and draft it holds (drafts go to the Trash) and disconnects Zotero and your folders. Your settings stay and your own files are never deleted. You are asked twice before anything happens.",
                   minHeight: 128) {
            Button("Reset Data…", role: .destructive) { ResetData.askAndReset(lib: lib) }
                .controlSize(.small).padding(.top, 2)
                .disabled(lib.indexing || !ResetData.hasAnythingToReset)
        }
    }
}
