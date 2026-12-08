import AppKit
import Combine
import EventKit

/// Reading due dates and draft deadlines in Apple Reminders, and draft deadlines in Calendar (see TaskSync for
/// the rules, AppleTasks for the EventKit side shared with the iPad). Off until the student switches it on and macOS
/// grants access.
final class CalendarSync: ObservableObject {
    static let shared = CalendarSync()

    @Published var remindersOn: Bool { didSet { d.set(remindersOn, forKey: "eventkit.reminders"); Study.shared.rescheduleAll() } }
    @Published var calendarOn: Bool { didSet { d.set(calendarOn, forKey: "eventkit.events") } }
    @Published var listID: String? { didSet { d.set(listID, forKey: "eventkit.list") } }
    @Published var calendarID: String? { didSet { d.set(calendarID, forKey: "eventkit.calendar") } }
    @Published var lists: [EKCalendar] = []
    @Published var calendars: [EKCalendar] = []
    @Published var status = ""

    let tasks = AppleTasks(linksURL: Library.shared.supportDir.appendingPathComponent("apple-tasks.json"))
    var store: EKEventStore { tasks.store }
    private let d = UserDefaults.standard
    private var bag = Set<AnyCancellable>()
    private var running = false, again = false
    private weak var lib: Library?

    private init() {
        remindersOn = UserDefaults.standard.bool(forKey: "eventkit.reminders")
        calendarOn = UserDefaults.standard.bool(forKey: "eventkit.events")
        listID = UserDefaults.standard.string(forKey: "eventkit.list")
        calendarID = UserDefaults.standard.string(forKey: "eventkit.calendar")
    }

    static var remindersGranted: Bool { AppleTasks.remindersGranted }
    static var eventsGranted: Bool { AppleTasks.eventsGranted }

    /// Syncs after changes in Passage, in Reminders or Calendar, and when the app comes to the front.
    func start(lib: Library) {
        self.lib = lib
        let triggers: [AnyPublisher<Void, Never>] = [
            Study.shared.$entries.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            Drafts.shared.$items.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            Drafts.shared.$savedAt.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            lib.$docs.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .EKEventStoreChanged).map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(triggers).debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sync() }.store(in: &bag)
        if remindersOn || calendarOn { refreshCalendars(); sync() }
    }

    // MARK: switching on

    func setReminders(_ on: Bool) {
        guard on else { remindersOn = false; return }
        Task {
            let ok = await tasks.requestReminders()
            await MainActor.run {
                guard ok else { return self.denied("Reminders") }
                self.refreshCalendars()
                if self.listID == nil || !self.lists.contains(where: { $0.calendarIdentifier == self.listID }) { self.listID = self.makeList()?.calendarIdentifier }
                self.remindersOn = self.listID != nil
                self.sync()
            }
        }
    }

    func setCalendar(_ on: Bool) {
        guard on else { calendarOn = false; return }
        Task {
            let ok = await tasks.requestEvents()
            await MainActor.run {
                guard ok else { return self.denied("Calendars") }
                self.refreshCalendars()
                if self.calendarID == nil || !self.calendars.contains(where: { $0.calendarIdentifier == self.calendarID }) {
                    self.calendarID = self.tasks.defaultCalendarID
                }
                self.calendarOn = self.calendarID != nil
                self.sync()
            }
        }
    }

    private func denied(_ what: String) {
        let a = NSAlert()
        a.messageText = "Passage has no access to \(what)"
        a.informativeText = "Allow it in System Settings, Privacy & Security, \(what), then switch this on again."
        a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn {
            let pane = what == "Reminders" ? "Privacy_Reminders" : "Privacy_Calendars"
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
    }

    /// Where titles in this list or calendar end up: the account behind it (A7). EventKit tells local, Exchange
    /// and CalDAV apart; iCloud and Google both use CalDAV, so the account's own name tells which.
    static func account(_ cal: EKCalendar?) -> (name: String, note: String) {
        guard let src = cal?.source else { return ("", "") }
        switch src.sourceType {
        case .local:
            return ("On My Mac", "Stays on this Mac.")
        case .exchange:
            return (src.title, "Syncs through Exchange, so the titles of papers and drafts are stored on that server.")
        case .calDAV, .mobileMe:
            let t = src.title.lowercased()
            if t.contains("icloud") { return ("iCloud", "Syncs through iCloud to your Apple devices, so the titles are stored by Apple.") }
            if t.contains("google") || t.contains("gmail") { return (src.title, "Syncs through Google, so the titles are stored on Google's servers.") }
            return (src.title, "Syncs through \(src.title), so the titles are stored on that server.")
        default:
            return (src.title, "Syncs through \(src.title).")
        }
    }
    func account(listID id: String?) -> (name: String, note: String) { Self.account(lists.first { $0.calendarIdentifier == id }) }
    func account(calendarID id: String?) -> (name: String, note: String) { Self.account(calendars.first { $0.calendarIdentifier == id }) }

    func refreshCalendars() {
        if Self.remindersGranted { lists = tasks.lists() }
        if Self.eventsGranted { calendars = tasks.calendars() }
    }

    /// A list called Passage, so everything Passage adds stays together and can be removed in one go.
    func makeList() -> EKCalendar? {
        switch tasks.makeList() {
        case .success(let c): refreshCalendars(); return c
        case .failure(let e): status = "Could not make the Passage list: \(e.localizedDescription)"; return nil
        }
    }

    // MARK: syncing

    /// What should be in Reminders and Calendar now.
    func desired() -> (reading: [TaskSync.Item], drafts: [TaskSync.Item], readKeys: Set<String>) {
        guard let lib else { return ([], [], []) }
        var reading: [TaskSync.Item] = []
        var readKeys = Set<String>()
        for (key, e) in Study.shared.entries {
            if e.status == "done" { readKeys.insert(key); continue }
            guard let due = e.due, let doc = lib.docs.first(where: { $0.citekey == key && !$0.isNote }) else { continue }
            reading.append(TaskSync.readingItem(key: key, title: doc.title, byline: doc.byline, due: due))
        }
        let drafts = DraftSummary.load(Drafts.shared.items, refs: lib.refs).compactMap { s -> TaskSync.Item? in
            guard let dl = s.deadline else { return nil }
            return TaskSync.draftItem(file: s.url.lastPathComponent, title: s.title, deadline: dl, target: s.target, words: s.words)
        }
        return (reading.sorted { $0.id < $1.id }, drafts.sorted { $0.id < $1.id }, readKeys)
    }

    func sync() {
        guard remindersOn || calendarOn else { return }
        if running { again = true; return }
        running = true
        let want = desired()
        let changed = tasks.sync(reading: want.reading, drafts: want.drafts, readKeys: want.readKeys,
                                 remindersListID: remindersOn ? listID : nil, calendarID: calendarOn ? calendarID : nil) { key in
            Study.shared.setStatus(key, "done")
        }
        status = "Up to date, " + Date().formatted(date: .omitted, time: .shortened) + (changed > 0 ? " (\(changed) changed)" : "")
        running = false
        if again { again = false; DispatchQueue.main.async { self.sync() } }
    }

    // MARK: testing (PASSAGE_WINDOW_SECTION=eventkit; see App.swift)

    func dump() -> String { tasks.dump() }
    func tickForTest(_ key: String) -> Bool { tasks.tickForTest(key) }

    /// Switches both off and removes everything Passage added (AppleTasks.removeEverything).
    func removeEverything() -> String {
        let r = tasks.removeEverything(listID: listID)
        remindersOn = false; calendarOn = false
        if r.listGone { listID = nil }
        status = ""
        return r.message
    }

    static func madeByPassage(_ r: EKReminder) -> Bool { AppleTasks.madeByPassage(r) }
    static func reminders(in list: EKCalendar, store: EKEventStore) -> [EKReminder] { AppleTasks.reminders(in: list, store: store) }

    /// What the student would remove: everything Passage added, after a confirmation.
    func confirmRemoveEverything() {
        let a = NSAlert()
        a.messageText = "Remove everything Passage added to Reminders and Calendar?"
        a.informativeText = "Passage switches both off and deletes the reminders and events it made, ticked-off reminders included, and the Passage list if nothing else is in it. Your own reminders and events stay."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        status = removeEverything()
    }
}
