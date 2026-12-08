import SwiftUI
import AppKit

// Everything Passage can send out of the Mac, in one place (Settings > Privacy), and the Privacy step of Setup.
// GDPR art. 7(3): stopping must be as easy as allowing, so every channel stops with one click and no question;
// turning it on again asks the same question as the first time. Texts: rnd/2026-12-08-passage-audit-mac/PRIVACY-TEKSTY.md.

/// Permissions to send something out, with the date they were given.
enum Consents {
    private static var d: UserDefaults { .standard }

    static func record(_ key: String) {
        d.set(true, forKey: key)
        d.set(Date(), forKey: key + ".date")
    }
    static func given(_ key: String) -> Bool { d.bool(forKey: key) }
    static func date(_ key: String) -> Date? { d.object(forKey: key + ".date") as? Date }
    /// `keepValue` leaves the setting itself alone (for settings that store false rather than nothing).
    static func revoke(_ key: String, keepValue: Bool = false) {
        if !keepValue { d.removeObject(forKey: key) }
        d.removeObject(forKey: key + ".date")
    }

    /// The AI permissions given so far, one per company (and per server for your own server).
    static func aiKeys() -> [String] {
        d.dictionaryRepresentation().keys
            .filter { $0.hasPrefix("ai.consent.") && !$0.hasSuffix(".date") && d.bool(forKey: $0) }
            .sorted()
    }
    static func revokeAllAI() { aiKeys().forEach { revoke($0) } }

    /// "Anthropic (Claude)" and "Ask and Fill" for "ai.consent.anthropic".
    static func describe(_ key: String) -> (to: String, use: String) {
        var rest = String(key.dropFirst("ai.consent.".count))
        var use = "Ask Your Library and Fill with AI"
        if rest.hasPrefix("organize.") { rest = String(rest.dropFirst("organize.".count)); use = "Organize with AI" }
        if rest == "ollama-cloud" { return ("Ollama cloud models (ollama.com)", use) }
        if rest.hasPrefix("custom.") { return ("Your server (\(rest.dropFirst("custom.".count)))", use) }
        if rest == "custom" { return ("Your server", use) }
        return (AIProvider(rawValue: rest)?.label ?? rest, use)
    }

    static func when(_ key: String) -> String {
        date(key).map { "Allowed \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Allowed before Passage 0.6"
    }
}

// MARK: - Privacy Center

struct PrivacySettings: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var ai = Assistant.shared
    @ObservedObject var updater = Updater.shared
    @ObservedObject var crossref = ReferenceLookup.shared
    @ObservedObject var calendar = CalendarSync.shared
    @ObservedObject var activity = Activity.shared
    @State private var stopped: [String: String] = [:]   // channel -> the line shown after Stop sending
    @State private var opened: Set<String> = []                // channels whose explanation is open
    @State private var tick = 0

    /// The channels that can send something right now, in plain words.
    static var active: [String] {
        let updater = Updater.shared, ai = Assistant.shared, crossref = ReferenceLookup.shared, calendar = CalendarSync.shared
        _ = updater
        var a: [String] = []
        #if !APPSTORE
        if updater.autoCheck { a.append("Update checks") }
        #endif
        if let to = ai.recipient { a.append("AI helper (\(to))") }
        if crossref.allowed { a.append("Reference lookups") }
        #if !APPSTORE
        if MCPInstall.claudeInstalled() { a.append("Claude") }
        if MCPInstall.codexInstalled() { a.append("ChatGPT") }
        #endif
        if calendar.remindersOn || calendar.calendarOn { a.append("Reminders and Calendar") }
        return a
    }

    var body: some View {
        let _ = tick
        let now = Self.active
        SwiftUI.Section {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: now.isEmpty ? "lock.shield.fill" : "arrow.up.forward.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(now.isEmpty ? Appearance.shared.success : Appearance.shared.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.isEmpty ? "Passage sends nothing right now."
                         : "\(now.count) \(now.count == 1 ? "thing can" : "things can") send data: \(now.joined(separator: ", ")).")
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text("Your library, notes, drafts and search index stay on this Mac. Each extra below says what it sends, to whom, and what you get.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if !now.isEmpty { Button("Stop All Sending") { stopAll() } }
            }
            .padding(.vertical, 4)
        }

        #if !APPSTORE
        SwiftUI.Section("Check for updates") {
            channel("arrow.down.circle", "Update checks", to: "GitHub",
                    how: "Once a day, or when you click Check Now, Passage asks GitHub for the list of Passage releases. Nothing from your library is sent. GitHub sees your IP address, like any website you visit.",
                    get: "Security fixes and new features as soon as they are out. Passage checks each download's signature before installing it.",
                    good: "If this is off, check now and then in Settings > Updates or on the release page.",
                    on: Binding(get: { updater.autoCheck }, set: { updater.autoCheck = $0; note("updates", $0 ? nil : "Stopped. Passage checks only when you click Check Now.") }),
                    key: "updates", consent: updater.autoCheck ? "autoUpdateCheck" : nil)
        }
        #endif

        SwiftUI.Section("AI helper") {
            channel("sparkles", "AI helper", to: ai.recipient ?? (ai.provider == .off ? "Nobody, the AI helper is off" : "Nobody, it runs on this Mac"),
                    how: "When you ask a question, Passage finds up to 8 passages in your library and sends them with your question to the AI you chose. The AI writes an answer that quotes only those passages. Organize with AI sends titles and the first lines of new papers; Fill with AI sends passages of the paper you fill in.",
                    get: "Quick answers across many papers, with the page to check each claim.",
                    good: "The company handles your question under its own privacy policy. For papers you can't share, choose Apple Intelligence, Ollama or LM Studio on this Mac.",
                    on: nil, key: "ai", consent: nil) {
                HStack {
                    Button("Choose in AI Helper…") { model.settingsCategory = .ai }
                    if ai.recipient != nil {
                        Button("Stop Sending") {
                            Consents.revokeAllAI(); ai.provider = .off
                            note("ai", "Stopped. Nothing more will be sent; the AI helper is off.")
                        }
                    }
                }
                .controlSize(.small)
            }
            let keys = Consents.aiKeys()
            if keys.isEmpty {
                Text("No company has permission yet. Passage asks before the first question goes to one.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(keys, id: \.self) { k in
                let what = Consents.describe(k)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(what.to): \(what.use)").font(.callout)
                        Text(Consents.when(k)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Stop Sending") {
                        Consents.revoke(k)
                        if ai.provider.consentKey("ai.consent", server: ai.customURL, model: ai.model) == k { ai.provider = .off }
                        note("ai", "Stopped. Nothing more will be sent to \(what.to); Passage will ask again before sending.")
                    }
                    .controlSize(.small)
                }
            }
            if AIClient.isOllamaCloudInUse(ai) {
                Label("The chosen Ollama model runs on ollama.com, not on this Mac. Models without \u{201C}cloud\u{201D} in the name stay here.", systemImage: "cloud")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                let saved = AIProvider.allCases.filter { $0.needsKey && ai.hasKey($0) }
                Menu("Delete API Key") {
                    ForEach(saved) { p in Button(p.label) { Keychain.set(p.rawValue, nil); ai.objectWillChange.send(); note("ai", "Deleted the \(p.label) key from the Keychain."); tick += 1 } }
                }
                .disabled(saved.isEmpty).fixedSize()
                Button("Delete Question History (\(ai.history.count))") { confirmDeleteHistory() }
                    .disabled(ai.history.isEmpty)
            }
            .controlSize(.small)
        }

        SwiftUI.Section("Look up reference details") {
            channel("text.book.closed", "Reference lookups", to: "Crossref",
                    how: "When you click Look Up, Passage sends the paper's DOI, or its title, first author and year, to Crossref, a free registry of scholarly papers.",
                    get: "Journal, volume, pages and DOI filled in for you, so your APA references are complete.",
                    good: "Only the details of that one paper are sent. Looked-up details are saved on this Mac. When this is off, Passage asks before each lookup.",
                    on: Binding(get: { crossref.allowed }, set: { crossref.allowed = $0; note("crossref", $0 ? nil : "Stopped. Passage asks before each lookup.") }),
                    key: "crossref", consent: crossref.allowed ? "crossref.allowed" : nil, onLabel: "Don't ask each time") {
                Button("Delete Looked-Up Details (\(crossref.count))") { crossref.removeAll(lib: lib) }
                    .controlSize(.small).disabled(crossref.count == 0)
            }
        }

        #if !APPSTORE
        SwiftUI.Section("Claude and ChatGPT") {
            channel("puzzlepiece.extension", "Passage inside Claude and ChatGPT", to: "Anthropic or OpenAI, through their own apps",
                    how: "Passage adds itself to the Claude and ChatGPT apps on this Mac. When you ask them about your papers, they can search your library and read passages. Passage can only be read, never changed.",
                    get: "Ask in the chat you already use and get answers with exact quotes and pages.",
                    good: "Passages Claude or ChatGPT read go to Anthropic or OpenAI as part of your chat.",
                    on: nil, key: "mcp", consent: nil) {
                HStack {
                    if MCPInstall.claudeInstalled() {
                        Button("Remove from Claude") { run("mcp", { try MCPInstall.removeFromClaude() }, "Removed from Claude. Restart Claude Desktop.") }
                    }
                    if MCPInstall.codexInstalled() {
                        Button("Remove from ChatGPT") { run("mcp", { try MCPInstall.removeFromCodex() }, "Removed from ChatGPT and Codex. Restart them.") }
                    }
                    if !MCPInstall.claudeInstalled() && !MCPInstall.codexInstalled() {
                        Text("Not added. Add it in Settings > AI Helper.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
            }
        }
        #endif

        SwiftUI.Section("Reminders and Calendar") {
            channel("checklist", "Reading and writing deadlines", to: "The account of the list you pick (On My Mac, iCloud, Google, Exchange)",
                    how: "Passage adds reading and writing deadlines to the list or calendar you choose. Titles of papers and drafts go with them.",
                    get: "Deadlines on your iPhone and Apple Watch, next to the rest of your plans.",
                    good: "iCloud, Google and Exchange lists sync to their servers. Pick an On My Mac list to keep them here.",
                    on: nil, key: "eventkit", consent: nil) {
                HStack {
                    if calendar.remindersOn || calendar.calendarOn {
                        let acc = [calendar.remindersOn ? calendar.account(listID: calendar.listID).name : nil,
                                   calendar.calendarOn ? calendar.account(calendarID: calendar.calendarID).name : nil].compactMap { $0 }.filter { !$0.isEmpty }
                        if !acc.isEmpty { Text("Now: " + Array(Set(acc)).sorted().joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        Button("Stop Adding") {
                            calendar.setReminders(false); calendar.setCalendar(false)
                            note("eventkit", "Stopped. Passage adds nothing more; what it added stays until you remove it.")
                        }
                        Button("Remove Everything Passage Added…") { calendar.confirmRemoveEverything() }
                    } else {
                        Text("Off. Turn it on in the Reading List with Sync.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
            }
        }

        SwiftUI.Section("Sent in the last \(Activity.days) days") {
            if activity.items.isEmpty {
                Text("Nothing was sent in the last \(Activity.days) days.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(activity.items.prefix(50)) { r in
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())).font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Text(r.to).font(.caption.weight(.semibold))
                        Text(r.what).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                    }
                }
                if activity.items.count > 50 { Text("and \(activity.items.count - 50) more").font(.caption).foregroundStyle(.secondary) }
                Button("Clear Activity") { activity.clear() }.controlSize(.small)
            }
        }

        SwiftUI.Section("Saved on this Mac") {
            saved("internaldrive", "Search index", "\(lib.docs.count) documents, \(lib.passageCount.formatted()) passages, \(size(lib.indexPath))",
                  delete: nil)
            saved("bubble.left.and.text.bubble.right", "Question history", "\(ai.history.count) questions and answers",
                  delete: ai.history.isEmpty ? nil : { confirmDeleteHistory() })
            saved("doc.on.clipboard", "Copied quotes", "\(lib.history.count) quotes in the Copied list",
                  delete: lib.history.isEmpty ? nil : { confirmDelete("copied quotes", count: lib.history.count, button: "Delete Copied List") { lib.clearHistory() } })
            saved("text.book.closed", "Looked-up details", "\(crossref.count) papers completed from Crossref",
                  delete: crossref.count == 0 ? nil : { crossref.removeAll(lib: lib) })
            HStack {
                Text("Passage keeps these in its own folder. Your PDFs, notes and Zotero library are never changed.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.supportDir]) }.controlSize(.small)
            }
        }

        SwiftUI.Section("Nothing to switch on") {
            info("wand.and.stars", "Shortcuts and Siri", to: "Nobody by itself",
                 "Find, Quote, Cite, Add to Reading List and Open work in Shortcuts and with Siri. Passage gives the result to the shortcut you run. A shortcut can pass it on, for example to Mail; that step is yours.")
            info("apple.intelligence", "Apple Intelligence", to: "Nobody, it runs on this Mac",
                 "Passage uses the model built into macOS on this Mac only, so your papers go nowhere. Answers are shorter than from bigger models.")
            info("doc.on.clipboard", "Universal Clipboard", to: "Your own Apple devices",
                 "When you copy a quote, macOS can offer it for pasting on your iPhone or iPad signed in to the same Apple Account. This is a macOS setting (General > AirDrop & Handoff).")
        }
    }

    // MARK: pieces

    /// One channel: name, recipient, an optional switch, and the three short explanations when opened.
    func channel(_ icon: String, _ title: String, to: String, how: String, get: String, good: String,
                 on: Binding<Bool>?, key: String, consent: String?, onLabel: String = "Allowed",
                 @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(Appearance.shared.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.semibold))
                    Text("Sends to: \(to)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let on { Toggle(onLabel, isOn: on).toggleStyle(.switch).labelsHidden().help(onLabel) }
            }
            // the whole line opens it, not only the arrow (found in the 0.6.0 click test)
            DisclosureGroup(isExpanded: Binding(get: { opened.contains(key) },
                                                set: { if $0 { opened.insert(key) } else { opened.remove(key) } })) {
                VStack(alignment: .leading, spacing: 6) {
                    part("How it works", how)
                    part("What you get", get)
                    part("Good to know", good)
                    if let consent { Text(Consents.when(consent)).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.top, 4)
            } label: {
                Button("How it works and what you get") {
                    withAnimation { if opened.contains(key) { opened.remove(key) } else { opened.insert(key) } }
                }
                .buttonStyle(.plain)
            }
            .font(.caption)
            extra()
            if let s = stopped[key] { Text(s).font(.caption).foregroundStyle(Appearance.shared.success) }
        }
        .padding(.vertical, 4)
    }

    func part(_ head: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(head).font(.caption.weight(.semibold))
            Text(body).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func info(_ icon: String, _ title: String, to: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text("Sends to: \(to)").font(.caption).foregroundStyle(.secondary)
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    func saved(_ icon: String, _ title: String, _ detail: String, delete: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let delete { Button("Delete\u{2026}", action: delete).controlSize(.small) }
        }
    }

    func size(_ path: String) -> String {
        let n = ["", "-wal", "-shm"].compactMap { try? FileManager.default.attributesOfItem(atPath: path + $0)[.size] as? Int64 }.reduce(0, +)
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    func confirmDelete(_ what: String, count: Int, button: String, _ action: () -> Void) {
        let a = NSAlert()
        a.messageText = "Delete \(what)?"
        a.informativeText = "Your \(count) \(what) will be removed from this Mac. This can't be undone."
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Keep")
        if a.runModal() == .alertFirstButtonReturn { action() }
    }

    func note(_ key: String, _ text: String?) { stopped[key] = text; tick += 1 }

    func run(_ key: String, _ f: () throws -> Void, _ ok: String) {
        do { try f(); note(key, ok) } catch { note(key, error.localizedDescription) }
    }

    /// Stops every channel at once, without a question (stopping must be as easy as allowing).
    func stopAll() {
        #if !APPSTORE
        updater.autoCheck = false
        if MCPInstall.claudeInstalled() { try? MCPInstall.removeFromClaude() }
        if MCPInstall.codexInstalled() { try? MCPInstall.removeFromCodex() }
        #endif
        Consents.revokeAllAI()
        if ai.recipient != nil { ai.provider = .off }
        crossref.allowed = false
        if calendar.remindersOn { calendar.setReminders(false) }
        if calendar.calendarOn { calendar.setCalendar(false) }
        for k in ["updates", "ai", "crossref", "mcp", "eventkit"] { stopped[k] = nil }
        stopped["ai"] = "Stopped. Passage sends nothing now. Turning anything on again asks first."
        tick += 1
    }

    func confirmDeleteHistory() {
        let a = NSAlert()
        a.messageText = "Delete question history?"
        a.informativeText = "Your \(ai.history.count) saved questions and answers will be removed from this Mac. This can't be undone."
        a.addButton(withTitle: "Delete History")
        a.addButton(withTitle: "Keep")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        ai.clearHistory()
    }
}

extension AIClient {
    /// Whether the AI helper is set to an Ollama model that runs on ollama.com.
    static func isOllamaCloudInUse(_ ai: Assistant) -> Bool { ai.provider == .ollama && AIProvider.isOllamaCloud(ai.model) }
}

// MARK: - Setup step

/// The Privacy step of Setup: what can send something, all off until switched on.
struct PrivacyIntro: View {
    @ObservedObject var ai: Assistant
    @ObservedObject var updater: Updater
    @ObservedObject var crossref = ReferenceLookup.shared
    /// Opens the AI helper step.
    var chooseAI: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your library stays on this Mac").font(.headline)
            Text("Passage finds and cites passages without going online. A few extras can send something out, and they are all off until you turn them on. Each one says what it sends and what you get.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                #if !APPSTORE
                row("arrow.down.circle", "Check for updates",
                    "Asks GitHub once a day if a new version is out, so you get fixes sooner.",
                    on: Binding(get: { updater.decided && updater.autoCheck }, set: { updater.autoCheck = $0 }))
                #endif
                row("text.book.closed", "Look up reference details",
                    "Asks Crossref for a paper's journal, pages and DOI when you click Look Up, so your citations are complete. Off means Passage asks each time.",
                    on: $crossref.allowed)
                row("sparkles", "AI helper",
                    "Answers questions about your papers. You pick on this Mac or a company, and Passage asks before anything is sent.",
                    on: Binding(get: { ai.provider != .off }, set: { on in
                        if on { chooseAI() } else { Consents.revokeAllAI(); ai.provider = .off }
                    }))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Also available, when you want it").font(.callout.weight(.semibold))
                #if !APPSTORE
                Label("Claude and ChatGPT can search your library: the Claude and ChatGPT step, or Settings > Privacy.", systemImage: "puzzlepiece.extension")
                #endif
                Label("Reading deadlines in Reminders and Calendar: Reading List > Sync.", systemImage: "checklist")
                Label("Passage actions in Shortcuts and Siri: always available, Passage itself sends nothing.", systemImage: "wand.and.stars")
            }
            .font(.caption).foregroundStyle(.secondary)
            Text("You can change all of this later in Settings > Privacy.").font(.caption).foregroundStyle(.secondary)
        }
    }

    func row(_ icon: String, _ title: String, _ text: String, on: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(Appearance.shared.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle(title, isOn: on).toggleStyle(.switch).labelsHidden()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }
}

// MARK: - AI buttons while the helper is off

/// Buttons that need the AI helper stay clickable when it is off and say why they cannot work yet, instead of
/// sitting greyed out without a word. Nothing is turned on here; the button only leads to the setting.
enum AIGate {
    static func ready(_ feature: String) -> Bool {
        guard Assistant.shared.provider == .off else { return true }
        let a = NSAlert()
        a.messageText = "\(feature) needs the AI helper"
        a.informativeText = "It drafts sample, method and findings from the paper's own passages, for you to check. Choose an AI helper first: one on this Mac sends nothing, and with a company Passage asks before anything is sent."
        a.addButton(withTitle: "Choose an AI Helper")
        a.addButton(withTitle: "Not Now")
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn, let app = AppController.shared {
            app.showSettings()
            app.mainModel.settingsCategory = .ai
        }
        return false
    }
}

// MARK: - What was sent (A5)

/// One thing that left the Mac: when, to whom, and in a few words what (never the passages themselves).
struct SentRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var to: String
    var what: String
}

/// The last 30 days of sending, kept in a file in Passage's folder (only this user can read it) and shown in
/// Settings > Privacy. Older entries are dropped when Passage starts and on every new entry.
final class Activity: ObservableObject {
    static let shared = Activity()
    static let days = 30
    @Published private(set) var items: [SentRecord] = []

    private var url: URL { Library.shared.supportDir.appendingPathComponent("sent-activity.json") }

    private init() {
        if let d = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([SentRecord].self, from: d) { items = list }
        prune()
    }

    func record(to: String, _ what: String) {
        let r = SentRecord(date: Date(), to: to, what: what)
        let add = { self.items.insert(r, at: 0); self.prune(); self.save() }
        if Thread.isMainThread { add() } else { DispatchQueue.main.async(execute: add) }
    }

    func clear() { items = []; try? FileManager.default.removeItem(at: url) }

    private func prune() {
        let limit = Date().addingTimeInterval(-Double(Self.days) * 86400)
        let kept = items.filter { $0.date >= limit }
        if kept.count != items.count { items = kept; save() }
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(items) else { return }
        PrivateFile.write(d, to: url)
    }
}

/// Files with what the student asked or sent: written atomically and readable by this user only.
enum PrivateFile {
    static func write(_ data: Data, to url: URL) {
        try? data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
