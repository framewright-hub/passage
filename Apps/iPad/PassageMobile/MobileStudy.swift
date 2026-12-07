import Foundation
import Combine
import UserNotifications

/// The reading list and the literature matrix on the iPad: study.json in the app's support folder, the same file
/// format as on the Mac (spec/study.md). A due date brings a notification at 9:00 on that day, as on the Mac.
@MainActor
final class MobileStudy: ObservableObject {
    @Published private(set) var entries: [String: StudyEntry] = [:]
    private let url: URL
    /// The sample library's papers get no notifications, as on the Mac.
    private var sampleKeys: Set<String>

    init(supportDir: URL) {
        url = supportDir.appendingPathComponent("study.json")
        entries = StudyBook.load(url)
        sampleKeys = Set(UserDefaults.standard.stringArray(forKey: "mobile.sampleStudyKeys") ?? [])
    }

    func entry(_ key: String) -> StudyEntry { entries[key] ?? StudyEntry() }

    private func put(_ key: String, _ e: StudyEntry) {
        entries[key] = e
        StudyBook.save(entries, to: url)
    }

    func setStatus(_ key: String, _ s: String) {
        var e = entry(key); e.status = s
        if s == "done" { e.due = nil }
        put(key, e); schedule(key, title: nil)
    }

    func setDue(_ key: String, _ d: Date?, title: String) {
        var e = entry(key); e.due = d
        if d != nil && e.status == "none" { e.status = "toRead" }
        put(key, e); schedule(key, title: title)
    }

    func setField(_ key: String, _ path: WritableKeyPath<StudyEntry, String>, _ value: String) {
        var e = entry(key)
        guard e[keyPath: path] != value else { return }
        e[keyPath: path] = value; e.aiFilled = false
        put(key, e)
    }

    /// The sample library's reading plan, added once when the sample is installed; entries of the student's own
    /// papers are never touched.
    func seedSample(from file: URL) {
        let seeds = StudyBook.seeds(from: file)
        guard !seeds.isEmpty else { return }
        for (k, v) in seeds where entries[k] == nil { entries[k] = v }
        sampleKeys.formUnion(seeds.keys)
        UserDefaults.standard.set(Array(sampleKeys), forKey: "mobile.sampleStudyKeys")
        StudyBook.save(entries, to: url)
    }

    /// passage://add-reading?key=…&due=…
    func addReading(_ key: String, due: Date?, title: String) {
        var e = entry(key)
        if e.status == "none" || e.status == "done" { e.status = "toRead" }
        if let due { e.due = due }
        put(key, e); schedule(key, title: title)
    }

    /// A matrix row the AI helper proposed; marked as such until the student edits it (aiFilled, spec/study.md).
    func fillFromAI(_ key: String, _ row: [String: String]) {
        var e = entry(key)
        e.sample = row["sample"] ?? e.sample; e.method = row["method"] ?? e.method; e.findings = row["findings"] ?? e.findings
        e.aiFilled = true
        put(key, e)
    }

    /// After Reminders is switched on or off: the notifications of every planned paper, made again or removed.
    func rescheduleAll(title: (String) -> String?) { for key in entries.keys { schedule(key, title: title(key)) } }

    var overdueCount: Int { entries.values.filter { StudyBook.isOverdue($0) }.count }

    /// A notification at 9:00 on the due day; asks for permission the first time a date is set.
    private func schedule(_ key: String, title: String?) {
        guard Bundle.main.bundleURL.pathExtension == "app", !sampleKeys.contains(key) else { return }
        let center = UNUserNotificationCenter.current()
        let id = "read-\(key)"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard !MobileTasks.remindersOn else { return }   // the reminder in Reminders rings instead
        let e = entry(key)
        guard let due = e.due, e.status != "done", StudyBook.daysLeft(due) >= 0 else { return }
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent()
            c.title = "Reading due today"
            c.body = title ?? key
            c.userInfo = ["link": PassageLink.open(key: key).absoluteString]
            var when = Calendar.current.dateComponents([.year, .month, .day], from: due)
            when.hour = 9
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}
