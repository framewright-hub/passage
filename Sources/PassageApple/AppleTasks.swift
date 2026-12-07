import Foundation
import EventKit

/// The EventKit side of TaskSync, shared by the Mac and the iPad: reading due dates and draft deadlines as reminders
/// in a Reminders list, draft deadlines as all-day events in a calendar. The rules are in TaskSync; this class only
/// reads and writes Reminders and Calendar, and never touches an item Passage did not make.
///
/// Both apps may sync into the same iCloud list. Before it makes a reminder or an event, Passage looks for one it made
/// on another device for the same paper or draft and takes that one over instead of making a second.
final class AppleTasks {
    struct Links: Codable { var reminders: [String: TaskSync.Link] = [:]; var events: [String: TaskSync.Link] = [:] }

    let store = EKEventStore()
    let linksURL: URL

    init(linksURL: URL) { self.linksURL = linksURL }

    /// What Passage made, by item id; kept next to the index (`apple-tasks.json`).
    var links: Links {
        get { (try? Data(contentsOf: linksURL)).flatMap { try? JSONDecoder().decode(Links.self, from: $0) } ?? Links() }
        set { if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: linksURL, options: .atomic) } }
    }

    static var remindersGranted: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    static var eventsGranted: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestReminders() async -> Bool { (try? await store.requestFullAccessToReminders()) ?? false }
    func requestEvents() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    /// Lists and calendars Passage may write to, by title.
    func lists() -> [EKCalendar] {
        Self.remindersGranted ? store.calendars(for: .reminder).filter(\.allowsContentModifications).sorted { $0.title < $1.title } : []
    }
    func calendars() -> [EKCalendar] {
        Self.eventsGranted ? store.calendars(for: .event).filter(\.allowsContentModifications).sorted { $0.title < $1.title } : []
    }
    var defaultCalendarID: String? { store.defaultCalendarForNewEvents?.calendarIdentifier ?? calendars().first?.calendarIdentifier }

    /// A list called Passage, so everything Passage adds stays together and can be removed in one go.
    func makeList() -> Result<EKCalendar, Error> {
        if let existing = lists().first(where: { $0.title == "Passage" }) { return .success(existing) }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = "Passage"
        guard let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
            return .failure(NSError(domain: "Passage", code: 1, userInfo: [NSLocalizedDescriptionKey: "No account for reminders"]))
        }
        c.source = source
        do { try store.saveCalendar(c, commit: true); return .success(c) } catch { return .failure(error) }
    }

    // MARK: syncing

    /// Brings Reminders and Calendar in line with Passage. `markRead` is called for a reading reminder ticked off in
    /// Reminders. Returns the number of changes.
    func sync(reading: [TaskSync.Item], drafts: [TaskSync.Item], readKeys: Set<String>,
              remindersListID: String?, calendarID: String?, markRead: (String) -> Void) -> Int {
        var all = links
        var changed = 0
        if let id = remindersListID, Self.remindersGranted, let list = store.calendar(withIdentifier: id) {
            changed += syncReminders(reading + drafts, readKeys: readKeys, list: list, links: &all.reminders, markRead: markRead)
        }
        if let id = calendarID, Self.eventsGranted, let cal = store.calendar(withIdentifier: id) {
            changed += syncEvents(drafts, calendar: cal, links: &all.events)
        }
        links = all
        return changed
    }

    private func syncReminders(_ items: [TaskSync.Item], readKeys: Set<String>, list: EKCalendar,
                               links: inout [String: TaskSync.Link], markRead: (String) -> Void) -> Int {
        // every reminder in the list, fetched once and only when needed: to find one iCloud gave a new identifier,
        // or one made for the same item on another device
        var inList: [EKReminder]?
        func listed() -> [EKReminder] {
            if let inList { return inList }
            let all = Self.reminders(in: list, store: store); inList = all; return all
        }
        var remote: [String: TaskSync.Remote] = [:]
        var byID: [String: EKReminder] = [:]
        for (id, l) in links where !l.deleted {
            var r = store.calendarItem(withIdentifier: l.remoteID) as? EKReminder
            if r == nil, let found = listed().first(where: { Self.matches($0, id: id) }) { r = found; links[id]?.remoteID = found.calendarItemIdentifier }
            guard let r else { continue }
            byID[r.calendarItemIdentifier] = r
            remote[r.calendarItemIdentifier] = Self.remote(r)
        }
        for it in items where links[it.id] == nil {
            if let found = listed().first(where: { Self.matches($0, id: it.id) && byID[$0.calendarItemIdentifier] == nil }) {
                // made by Passage on another device: take it over; the plan updates it when it differs
                links[it.id] = .init(remoteID: found.calendarItemIdentifier, signature: it.signature)
                byID[found.calendarItemIdentifier] = found
                remote[found.calendarItemIdentifier] = Self.remote(found)
            }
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
                markRead(key); count += 1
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
            remote[e.calendarItemIdentifier] = Self.remote(e)
        }
        for it in items where links[it.id] == nil {
            if let found = event(for: it, in: calendar), byID[found.calendarItemIdentifier] == nil {
                links[it.id] = .init(remoteID: found.calendarItemIdentifier, signature: it.signature)
                byID[found.calendarItemIdentifier] = found
                remote[found.calendarItemIdentifier] = Self.remote(found)
            }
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

    /// An event Passage made for the same draft, within a year of its deadline.
    private func event(for it: TaskSync.Item, in calendar: EKCalendar) -> EKEvent? {
        guard let day = Calendar.current.date(from: it.day),
              let from = Calendar.current.date(byAdding: .year, value: -1, to: day),
              let to = Calendar.current.date(byAdding: .year, value: 1, to: day) else { return nil }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: [calendar])
        return store.events(matching: pred).first { Self.eventMatches($0, id: it.id) }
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

    private static func remote(_ r: EKReminder) -> TaskSync.Remote {
        .init(title: r.title ?? "", day: r.dueDateComponents, notes: r.notes, url: r.url, completed: r.isCompleted)
    }
    private static func remote(_ e: EKEvent) -> TaskSync.Remote {
        .init(title: e.title ?? "", day: TaskSync.day(e.startDate), notes: e.notes, url: e.url)
    }

    /// A reminder Passage made for this item: a reading reminder by its passage:// link, a draft by its note.
    static func matches(_ r: EKReminder, id: String) -> Bool {
        if id.hasPrefix("read:") { return r.url == PassageLink.open(key: String(id.dropFirst(5))) }
        let file = String(id.dropFirst("draft:".count))
        return (r.notes ?? "").components(separatedBy: "\n").first == TaskSync.draftNote + file
    }

    static func eventMatches(_ e: EKEvent, id: String) -> Bool {
        guard id.hasPrefix("draft:") else { return false }
        return (e.notes ?? "").components(separatedBy: "\n").first == TaskSync.draftNote + String(id.dropFirst("draft:".count))
    }

    static func madeByPassage(_ r: EKReminder) -> Bool {
        r.url?.scheme == PassageLink.scheme || (r.notes ?? "").hasPrefix(TaskSync.draftNote)
    }

    static func reminders(in list: EKCalendar, store: EKEventStore) -> [EKReminder] {
        let sem = DispatchSemaphore(value: 0)
        var all: [EKReminder] = []
        store.fetchReminders(matching: store.predicateForReminders(in: [list])) { all = $0 ?? []; sem.signal() }
        _ = sem.wait(timeout: .now() + 5)
        return all
    }

    // MARK: removing

    /// Removes everything Passage added: its events, every reminder in the list that Passage made (ticked-off ones
    /// too, recognised by their passage:// link or draft note), and the Passage list when nothing else is left in it.
    /// Reminders and events the student made are never touched. Returns a message and whether the list went.
    func removeEverything(listID: String?) -> (message: String, listGone: Bool) {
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
            for r in Self.reminders(in: list, store: store) where linked.contains(r.calendarItemIdentifier) || Self.madeByPassage(r) {
                if (try? store.remove(r, commit: false)) != nil { removed += 1 }
            }
            try? store.commit()
            if list.title == "Passage", Self.reminders(in: list, store: store).isEmpty {
                listGone = (try? store.removeCalendar(list, commit: true)) != nil
            }
        }
        try? store.commit()
        links = Links()
        return ("Removed \(removed) \(removed == 1 ? "item" : "items")" + (listGone ? " and the Passage list." : "."), listGone)
    }

    // MARK: testing

    /// Everything Passage made, as it is in Reminders and Calendar now, for test logs.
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
}
