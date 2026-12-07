import Foundation

/// What Passage keeps in Apple Reminders and Calendar, and how it reconciles both sides. No EventKit here, so the
/// rules can be tested without touching anyone's reminders.
///
/// Rules:
/// - Every paper on the reading list with a due date, and every draft with a deadline, has one reminder.
///   Draft deadlines can also be all-day events in a calendar.
/// - Passage changes only items it made (their identifiers are remembered), never anything else in a list.
/// - A reading reminder ticked off in Reminders marks the paper as read in Passage; a paper marked read in Passage
///   ticks its reminder off. A reading reminder is deleted when the due date is cleared or the paper leaves the list.
/// - An item the student deleted in Reminders or Calendar is not made again, until its date or title changes.
enum TaskSync {
    struct Item: Equatable {
        var id: String               // read:<citekey> or draft:<file name>
        var title: String
        var day: DateComponents      // year, month, day
        var notes: String
        var url: URL?
        /// what the student would notice changing; a deleted item comes back only when this changes
        var signature: String { "\(title)|\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)" }
    }

    /// An item as it is in Reminders or Calendar now.
    struct Remote: Equatable {
        var title: String
        var day: DateComponents?
        var notes: String?
        var url: URL?
        var completed = false
    }

    /// What Passage remembers about an item it made.
    struct Link: Codable, Equatable {
        var remoteID: String
        var signature: String
        /// the student deleted it; kept so it is not made again with the same date and title
        var deleted = false
    }

    enum Action: Equatable {
        case create(Item)
        case update(remoteID: String, Item)
        case complete(remoteID: String)
        case delete(remoteID: String)
        case markRead(citekey: String)
        /// forget the link (or keep a deleted marker when `tombstone` is set)
        case forget(id: String, tombstone: String?)
    }

    static func readingID(_ key: String) -> String { "read:" + key }
    static func draftID(_ file: String) -> String { "draft:" + file }

    /// The first line of a draft reminder's or event's note; Passage recognises its own items by it.
    static let draftNote = "Draft in Passage: "

    /// A paper on the reading list with a due date: "Read: title" at 9:00 on that day, with a link back to Passage.
    static func readingItem(key: String, title: String, byline: String, due: Date) -> Item {
        let link = PassageLink.open(key: key)
        return Item(id: readingID(key), title: "Read: " + title, day: day(due),
                    notes: [byline, "Open in Passage: " + link.absoluteString].filter { !$0.isEmpty }.joined(separator: "\n"), url: link)
    }

    /// A draft with a deadline: "Hand in: title", with the word goal in the note.
    static func draftItem(file: String, title: String, deadline: Date, target: Int?, words: Int) -> Item {
        var notes = draftNote + file
        if let target { notes += "\nWord goal: \(target), written so far: \(words)" }
        return Item(id: draftID(file), title: "Hand in: " + title, day: day(deadline), notes: notes, url: nil)
    }

    static func day(_ d: Date, calendar: Calendar = .current) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: d)
    }

    /// The reconciliation for one kind of item (reminders or events).
    /// - Parameters:
    ///   - desired: what should exist now
    ///   - links: what Passage made before, by item id
    ///   - remote: the current state of those items, by remote id (missing: the student deleted it)
    ///   - readKeys: papers marked read in Passage (their reminders are ticked off, not deleted)
    ///   - completable: true for reminders, false for calendar events
    static func plan(desired: [Item], links: [String: Link], remote: [String: Remote], readKeys: Set<String>, completable: Bool) -> [Action] {
        var actions: [Action] = []
        let wanted = Dictionary(desired.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        for item in desired {
            guard let link = links[item.id] else { actions.append(.create(item)); continue }
            if link.deleted || remote[link.remoteID] == nil {
                // deleted by the student: make it again only when the date or title has changed since
                if link.signature == item.signature {
                    if !link.deleted { actions.append(.forget(id: item.id, tombstone: link.signature)) }
                } else {
                    actions.append(.forget(id: item.id, tombstone: nil))
                    actions.append(.create(item))
                }
                continue
            }
            let r = remote[link.remoteID]!
            if completable && r.completed {
                // ticked off in Reminders
                if item.id.hasPrefix("read:") { actions.append(.markRead(citekey: String(item.id.dropFirst(5)))) }
                continue
            }
            if r.title != item.title || !sameDay(r.day, item.day) || (r.notes ?? "") != item.notes || r.url != item.url {
                actions.append(.update(remoteID: link.remoteID, item))
            }
        }

        for (id, link) in links where wanted[id] == nil {
            if link.deleted { actions.append(.forget(id: id, tombstone: nil)); continue }
            if let r = remote[link.remoteID] {
                let key = id.hasPrefix("read:") ? String(id.dropFirst(5)) : nil
                if completable, let key, readKeys.contains(key) {
                    if !r.completed { actions.append(.complete(remoteID: link.remoteID)) }
                } else if !(completable && r.completed) {
                    actions.append(.delete(remoteID: link.remoteID))   // a finished reminder stays as history
                }
            }
            actions.append(.forget(id: id, tombstone: nil))
        }
        return actions
    }

    static func sameDay(_ a: DateComponents?, _ b: DateComponents) -> Bool {
        guard let a else { return false }
        return a.year == b.year && a.month == b.month && a.day == b.day
    }
}
