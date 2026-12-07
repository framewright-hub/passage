import Foundation
import Combine
import EventKit
#if canImport(UIKit)
import UIKit
#endif

/// Reminders and Calendar on the iPad, as on the Mac: reading due dates and draft deadlines as reminders in a list,
/// draft deadlines as all-day events (TaskSync for the rules, AppleTasks for EventKit). Off until switched on in
/// Settings and allowed by iPadOS. While Reminders is on, the reading list's own notification is not used, so a due
/// date does not ring twice.
@MainActor
final class MobileTasks: ObservableObject {
    @Published private(set) var remindersOn: Bool
    @Published private(set) var calendarOn: Bool
    @Published var listID: String? { didSet { d.set(listID, forKey: Key.list); sync() } }
    @Published var calendarID: String? { didSet { d.set(calendarID, forKey: Key.calendar); sync() } }
    @Published private(set) var lists: [EKCalendar] = []
    @Published private(set) var calendars: [EKCalendar] = []
    @Published private(set) var status = ""
    /// Set when iPadOS said no; the view offers the Settings app.
    @Published var denied: String?

    enum Key {
        static let reminders = "mobile.eventkit.reminders", events = "mobile.eventkit.events"
        static let list = "mobile.eventkit.list", calendar = "mobile.eventkit.calendar"
    }
    static var remindersOn: Bool { UserDefaults.standard.bool(forKey: Key.reminders) }

    let tasks: AppleTasks
    private let d = UserDefaults.standard
    private var bag = Set<AnyCancellable>()
    private var running = false, again = false
    private weak var library: MobileLibrary?

    init(supportDir: URL) {
        tasks = AppleTasks(linksURL: supportDir.appendingPathComponent("apple-tasks.json"))
        remindersOn = UserDefaults.standard.bool(forKey: Key.reminders)
        calendarOn = UserDefaults.standard.bool(forKey: Key.events)
        listID = UserDefaults.standard.string(forKey: Key.list)
        calendarID = UserDefaults.standard.string(forKey: Key.calendar)
    }

    /// Syncs after changes in Passage, in Reminders or Calendar, and when the app comes to the front.
    func start(library: MobileLibrary) {
        self.library = library
        var triggers: [AnyPublisher<Void, Never>] = [
            library.study.$entries.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.drafts.$items.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.drafts.$savedAt.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$docs.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .EKEventStoreChanged).map { _ in () }.eraseToAnyPublisher(),
        ]
        #if canImport(UIKit)
        triggers.append(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () }.eraseToAnyPublisher())
        #endif
        Publishers.MergeMany(triggers).debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sync() }.store(in: &bag)
        if remindersOn || calendarOn { refresh(); sync() }
    }

    func refresh() { lists = tasks.lists(); calendars = tasks.calendars() }

    // MARK: switching

    func setReminders(_ on: Bool) {
        guard on else { switchReminders(false); return }
        Task {
            guard await tasks.requestReminders() else { denied = "Reminders"; switchReminders(false); return }
            refresh()
            if listID == nil || !lists.contains(where: { $0.calendarIdentifier == listID }) {
                switch tasks.makeList() {
                case .success(let c): refresh(); listID = c.calendarIdentifier
                case .failure(let e): status = "Could not make the Passage list: \(e.localizedDescription)"
                }
            }
            switchReminders(listID != nil)
            sync()
        }
    }

    func setCalendar(_ on: Bool) {
        guard on else { calendarOn = false; d.set(false, forKey: Key.events); return }
        Task {
            guard await tasks.requestEvents() else { denied = "Calendars"; calendarOn = false; d.set(false, forKey: Key.events); return }
            refresh()
            if calendarID == nil || !calendars.contains(where: { $0.calendarIdentifier == calendarID }) { calendarID = tasks.defaultCalendarID }
            calendarOn = calendarID != nil
            d.set(calendarOn, forKey: Key.events)
            sync()
        }
    }

    private func switchReminders(_ on: Bool) {
        remindersOn = on
        d.set(on, forKey: Key.reminders)
        // the reading list's own notifications go when reminders take over, and come back after
        if let library { library.study.rescheduleAll { key in library.docs.first { $0.citekey == key }?.title } }
    }

    // MARK: syncing

    /// What should be in Reminders and Calendar now; the same items as on the Mac.
    static func desired(entries: [String: StudyEntry], docs: [DocRow], drafts: [DraftText.Item])
        -> (reading: [TaskSync.Item], drafts: [TaskSync.Item], readKeys: Set<String>) {
        var reading: [TaskSync.Item] = []
        var readKeys = Set<String>()
        for (key, e) in entries {
            if e.status == "done" { readKeys.insert(key); continue }
            guard let due = e.due, let doc = docs.first(where: { $0.citekey == key && !$0.isNote }) else { continue }
            reading.append(TaskSync.readingItem(key: key, title: doc.title, byline: doc.byline, due: due))
        }
        let draftItems = drafts.compactMap { it -> TaskSync.Item? in
            let text = (try? String(contentsOf: it.url, encoding: .utf8)) ?? ""
            guard let dl = DraftText.deadline(text) else { return nil }
            return TaskSync.draftItem(file: it.url.lastPathComponent, title: it.title, deadline: dl,
                                      target: DraftText.target(text), words: DraftText.wordCount(text))
        }
        return (reading.sorted { $0.id < $1.id }, draftItems.sorted { $0.id < $1.id }, readKeys)
    }

    func sync() {
        guard remindersOn || calendarOn, let library else { return }
        if running { again = true; return }
        running = true
        let want = Self.desired(entries: library.study.entries, docs: library.docs, drafts: library.drafts.items)
        let study = library.study
        let changed = tasks.sync(reading: want.reading, drafts: want.drafts, readKeys: want.readKeys,
                                 remindersListID: remindersOn ? listID : nil, calendarID: calendarOn ? calendarID : nil) { key in
            study.setStatus(key, "done")
        }
        status = "Up to date, " + Date().formatted(date: .omitted, time: .shortened) + (changed > 0 ? " (\(changed) changed)" : "")
        running = false
        if again { again = false; DispatchQueue.main.async { self.sync() } }
    }

    /// Switches both off and removes everything Passage added; the student's own reminders and events stay.
    func removeEverything() {
        let r = tasks.removeEverything(listID: listID)
        calendarOn = false; d.set(false, forKey: Key.events)
        switchReminders(false)
        if r.listGone { listID = nil }
        status = r.message
        refresh()
    }
}
