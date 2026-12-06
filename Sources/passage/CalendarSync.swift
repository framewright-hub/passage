import AppKit
import Combine
import EventKit

/// Reading due dates and draft deadlines in Apple Reminders, and draft deadlines in Calendar (see TaskSync for
/// the rules). Off until the student switches it on and macOS grants access.
final class CalendarSync: ObservableObject {
    static let shared = CalendarSync()

    @Published var remindersOn: Bool { didSet { d.set(remindersOn, forKey: "eventkit.reminders"); Study.shared.rescheduleAll() } }
    @Published var calendarOn: Bool { didSet { d.set(calendarOn, forKey: "eventkit.events") } }
    @Published var listID: String? { didSet { d.set(listID, forKey: "eventkit.list") } }
    @Published var calendarID: String? { didSet { d.set(calendarID, forKey: "eventkit.calendar") } }
    @Published var lists: [EKCalendar] = []
    @Published var calendars: [EKCalendar] = []
    @Published var status = ""

    let store = EKEventStore()
    private let d = UserDefaults.standard
    private var bag = Set<AnyCancellable>()
    private var running = false, again = false
    private weak var lib: Library?

    private struct Links: Codable { var reminders: [String: TaskSync.Link] = [:]; var events: [String: TaskSync.Link] = [:] }
    private var linksURL: URL { Library.shared.supportDir.appendingPathComponent("apple-tasks.json") }
    private var links: Links {
        get { (try? Data(contentsOf: linksURL)).flatMap { try? JSONDecoder().decode(Links.self, from: $0) } ?? Links() }
        set { if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: linksURL, options: .atomic) } }
    }

    private init() {
        remindersOn = UserDefaults.standard.bool(forKey: "eventkit.reminders")
        calendarOn = UserDefaults.standard.bool(forKey: "eventkit.events")
        listID = UserDefaults.standard.string(forKey: "eventkit.list")
        calendarID = UserDefaults.standard.string(forKey: "eventkit.calendar")
    }

    static var remindersGranted: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    static var eventsGranted: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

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
            let ok = (try? await store.requestFullAccessToReminders()) ?? false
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
            let ok = (try? await store.requestFullAccessToEvents()) ?? false
            await MainActor.run {
                guard ok else { return self.denied("Calendars") }
                self.refreshCalendars()
                if self.calendarID == nil || !self.calendars.contains(where: { $0.calendarIdentifier == self.calendarID }) {
                    self.calendarID = self.store.defaultCalendarForNewEvents?.calendarIdentifier ?? self.calendars.first?.calendarIdentifier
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

    func refreshCalendars() {
        if Self.remindersGranted { lists = store.calendars(for: .reminder).filter(\.allowsContentModifications).sorted { $0.title < $1.title } }
        if Self.eventsGranted { calendars = store.calendars(for: .event).filter(\.allowsContentModifications).sorted { $0.title < $1.title } }
    }

    /// A list called Passage, so everything Passage adds stays together and can be removed in one go.
    func makeList() -> EKCalendar? {
        if let existing = lists.first(where: { $0.title == "Passage" }) { return existing }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = "Passage"
        guard let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else { return nil }
        c.source = source
        do { try store.saveCalendar(c, commit: true) } catch { status = "Could not make the Passage list: \(error.localizedDescription)"; return nil }
        refreshCalendars()
        return c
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
            let link = PassageLink.open(key: key)
            reading.append(.init(id: TaskSync.readingID(key), title: "Read: " + doc.title, day: TaskSync.day(due),
                                 notes: [doc.byline, "Open in Passage: " + link.absoluteString].filter { !$0.isEmpty }.joined(separator: "\n"),
                                 url: link))
        }
        let drafts = DraftSummary.load(Drafts.shared.items, refs: lib.refs).compactMap { s -> TaskSync.Item? in
            guard let dl = s.deadline else { return nil }
            var notes = "Draft in Passage: " + s.url.lastPathComponent
            if let t = s.target { notes += "\nWord goal: \(t), written so far: \(s.words)" }
            return .init(id: TaskSync.draftID(s.url.lastPathComponent), title: "Hand in: " + s.title, day: TaskSync.day(dl), notes: notes, url: nil)
        }
        return (reading.sorted { $0.id < $1.id }, drafts.sorted { $0.id < $1.id }, readKeys)
    }

    func sync() {
        guard remindersOn || calendarOn else { return }
        if running { again = true; return }
        running = true
        let want = desired()
        var all = links
        var changed = 0
        if remindersOn, Self.remindersGranted, let list = store.calendar(withIdentifier: listID ?? "") {
            changed += syncReminders(want.reading + want.drafts, readKeys: want.readKeys, list: list, links: &all.reminders)
        }
        if calendarOn, Self.eventsGranted, let cal = store.calendar(withIdentifier: calendarID ?? "") {
            changed += syncEvents(want.drafts, calendar: cal, links: &all.events)
        }
        links = all
        status = "Up to date, " + Date().formatted(date: .omitted, time: .shortened) + (changed > 0 ? " (\(changed) changed)" : "")
        running = false
        if again { again = false; DispatchQueue.main.async { self.sync() } }
    }

    private func syncReminders(_ items: [TaskSync.Item], readKeys: Set<String>, list: EKCalendar, links: inout [String: TaskSync.Link]) -> Int {
        var remote: [String: TaskSync.Remote] = [:]
        var byID: [String: EKReminder] = [:]
        for (id, l) in links where !l.deleted {
            var r = store.calendarItem(withIdentifier: l.remoteID) as? EKReminder
            if r == nil, let found = relink(id, in: list) { r = found; links[id]?.remoteID = found.calendarItemIdentifier }
            guard let r else { continue }
            byID[r.calendarItemIdentifier] = r
            remote[r.calendarItemIdentifier] = .init(title: r.title ?? "", day: r.dueDateComponents, notes: r.notes, url: r.url, completed: r.isCompleted)
        }
        let actions = TaskSync.plan(desired: items, links: links, remote: remote, readKeys: readKeys, completable: true)
        var count = 0
        for a in actions {
            switch a {
            case .create(let it):
                let r = EKReminder(eventStore: store); r.calendar = list
                fill(r, it)
                if (try? store.save(r, commit: false)) != nil { links[it.id] = .init(remoteID: r.calendarItemIdentifier, signature: it.signature); count += 1 }
            case .update(let rid, let it):
                if let r = byID[rid] { fill(r, it); if (try? store.save(r, commit: false)) != nil { links[it.id]?.signature = it.signature; count += 1 } }
            case .complete(let rid):
                if let r = byID[rid] { r.isCompleted = true; try? store.save(r, commit: false); count += 1 }
            case .delete(let rid):
                if let r = byID[rid] { try? store.remove(r, commit: false); count += 1 }
            case .markRead(let key):
                Study.shared.setStatus(key, "done"); count += 1
            case .forget(let id, let tomb):
                if let tomb { links[id] = .init(remoteID: links[id]?.remoteID ?? "", signature: tomb, deleted: true) } else { links[id] = nil }
            }
        }
        try? store.commit()
        return count
    }

    private func syncEvents(_ items: [TaskSync.Item], calendar: EKCalendar, links: inout [String: TaskSync.Link]) -> Int {
        var remote: [String: TaskSync.Remote] = [:]
        var byID: [String: EKEvent] = [:]
        for (_, l) in links where !l.deleted {
            guard let e = store.calendarItem(withIdentifier: l.remoteID) as? EKEvent else { continue }
            byID[e.calendarItemIdentifier] = e
            remote[e.calendarItemIdentifier] = .init(title: e.title ?? "", day: TaskSync.day(e.startDate), notes: e.notes, url: e.url)
        }
        let actions = TaskSync.plan(desired: items, links: links, remote: remote, readKeys: [], completable: false)
        var count = 0
        for a in actions {
            switch a {
            case .create(let it):
                let e = EKEvent(eventStore: store); e.calendar = calendar
                fill(e, it)
                if (try? store.save(e, span: .thisEvent, commit: false)) != nil { links[it.id] = .init(remoteID: e.calendarItemIdentifier, signature: it.signature); count += 1 }
            case .update(let rid, let it):
                if let e = byID[rid] { fill(e, it); if (try? store.save(e, span: .thisEvent, commit: false)) != nil { links[it.id]?.signature = it.signature; count += 1 } }
            case .delete(let rid):
                if let e = byID[rid] { try? store.remove(e, span: .thisEvent, commit: false); count += 1 }
            case .forget(let id, let tomb):
                if let tomb { links[id] = .init(remoteID: links[id]?.remoteID ?? "", signature: tomb, deleted: true) } else { links[id] = nil }
            case .complete, .markRead: break
            }
        }
        try? store.commit()
        return count
    }

    private func fill(_ r: EKReminder, _ it: TaskSync.Item) {
        r.title = it.title; r.notes = it.notes; r.url = it.url
        var due = it.day; due.hour = 9; due.minute = 0
        r.dueDateComponents = due
        r.alarms?.forEach { r.removeAlarm($0) }
        if let at = Calendar.current.date(from: due), at > Date() { r.addAlarm(EKAlarm(absoluteDate: at)) }
    }

    private func fill(_ e: EKEvent, _ it: TaskSync.Item) {
        e.title = it.title; e.notes = it.notes; e.url = it.url
        let start = Calendar.current.date(from: it.day) ?? Date()
        e.isAllDay = true; e.startDate = start; e.endDate = start
    }

    // MARK: testing (PASSAGE_WINDOW_SECTION=eventkit; see App.swift)

    /// Everything Passage made, as it is in Reminders and Calendar now, for the test log.
    func dump() -> String {
        var lines: [String] = []
        let l = links
        for (id, link) in l.reminders.sorted(by: { $0.key < $1.key }) {
            if link.deleted { lines.append("REM \(id) deleted-by-hand"); continue }
            guard let r = store.calendarItem(withIdentifier: link.remoteID) as? EKReminder else { lines.append("REM \(id) MISSING"); continue }
            let due = r.dueDateComponents.map { "\($0.year ?? 0)-\($0.month ?? 0)-\($0.day ?? 0) \($0.hour ?? 0):00" } ?? "-"
            lines.append("REM \(id) | \(r.title ?? "") | due \(due) | done \(r.isCompleted) | alarms \(r.alarms?.count ?? 0) | list \(r.calendar.title) | url \(r.url?.absoluteString ?? "-")")
        }
        for (id, link) in l.events.sorted(by: { $0.key < $1.key }) {
            guard let e = store.calendarItem(withIdentifier: link.remoteID) as? EKEvent else { lines.append("EVT \(id) MISSING"); continue }
            lines.append("EVT \(id) | \(e.title ?? "") | \(e.startDate.formatted(date: .numeric, time: .omitted)) | all-day \(e.isAllDay) | calendar \(e.calendar.title)")
        }
        return lines.joined(separator: "\n")
    }

    /// As if the student ticked the reading reminder off in Reminders.
    func tickForTest(_ key: String) -> Bool {
        guard let id = links.reminders[TaskSync.readingID(key)]?.remoteID, let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        r.isCompleted = true
        return (try? store.save(r, commit: true)) != nil
    }

    /// Switches both off and removes everything Passage added: its events, every reminder in the chosen list that
    /// Passage made (ticked-off ones too, recognised by their passage:// link or draft note), and the Passage list
    /// when nothing else is left in it. Reminders and events the student made are never touched.
    func removeEverything() -> String {
        var removed = 0
        let l = links
        if Self.eventsGranted {
            for link in l.events.values where !link.deleted {
                if let e = store.calendarItem(withIdentifier: link.remoteID) as? EKEvent, (try? store.remove(e, span: .thisEvent, commit: false)) != nil { removed += 1 }
            }
        }
        var listGone = false
        if Self.remindersGranted, let list = store.calendar(withIdentifier: listID ?? "") {
            let linked = Set(l.reminders.values.map(\.remoteID))
            let all = Self.reminders(in: list, store: store)
            for r in all where linked.contains(r.calendarItemIdentifier) || Self.madeByPassage(r) {
                if (try? store.remove(r, commit: false)) != nil { removed += 1 }
            }
            try? store.commit()
            if list.title == "Passage", Self.reminders(in: list, store: store).isEmpty {
                listGone = (try? store.removeCalendar(list, commit: true)) != nil
            }
        }
        try? store.commit()
        links = Links()
        remindersOn = false; calendarOn = false
        if listGone { listID = nil }
        status = ""
        return "Removed \(removed) \(removed == 1 ? "item" : "items")" + (listGone ? " and the Passage list." : ".")
    }

    static func madeByPassage(_ r: EKReminder) -> Bool {
        r.url?.scheme == PassageLink.scheme || (r.notes ?? "").hasPrefix("Draft in Passage: ")
    }

    static func reminders(in list: EKCalendar, store: EKEventStore) -> [EKReminder] {
        let sem = DispatchSemaphore(value: 0)
        var all: [EKReminder] = []
        store.fetchReminders(matching: store.predicateForReminders(in: [list])) { all = $0 ?? []; sem.signal() }
        _ = sem.wait(timeout: .now() + 5)
        return all
    }

    /// What the student would remove: everything Passage added, after a confirmation.
    func confirmRemoveEverything() {
        let a = NSAlert()
        a.messageText = "Remove everything Passage added to Reminders and Calendar?"
        a.informativeText = "Passage switches both off and deletes the reminders and events it made, ticked-off reminders included, and the Passage list if nothing else is in it. Your own reminders and events stay."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        status = removeEverything()
    }

    /// iCloud can give a reminder a new identifier; find it again in the list by its passage:// link or title.
    private func relink(_ id: String, in list: EKCalendar) -> EKReminder? {
        let pred = store.predicateForReminders(in: [list])
        let sem = DispatchSemaphore(value: 0)
        var all: [EKReminder] = []
        store.fetchReminders(matching: pred) { all = $0 ?? []; sem.signal() }
        guard sem.wait(timeout: .now() + 5) == .success else { return nil }
        let key = id.hasPrefix("read:") ? String(id.dropFirst(5)) : nil
        if let key {
            let url = PassageLink.open(key: key)
            return all.first { $0.url == url }
        }
        let file = String(id.dropFirst("draft:".count))
        return all.first { ($0.notes ?? "").contains("Draft in Passage: " + file) }
    }
}
