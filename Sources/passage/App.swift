import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import CoreSpotlight

extension Hit: Identifiable { var id: Int64 { chunkID } }

// MARK: - Quick search panel (Control-Option-Space)

final class PanelState: ObservableObject {
    @Published var query = ""
    @Published var results: [Hit] = []
    @Published var selected = 0
    @Published var flash = ""
    @Published var focusTick = 0
}

struct ResultRow: View {
    @ObservedObject var lib: Library
    let hit: Hit
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                KindIcon(kind: hit.kind, isNote: lib.isNote(hit))
                Text(hit.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 12)
                Text(lib.citation(hit)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(hit.text).font(.system(size: 12.5)).foregroundStyle(.primary.opacity(0.85)).lineLimit(3)
            if let c = hit.comment {
                Text("Your note: " + c).font(.system(size: 11.5)).italic().foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Appearance.shared.accent.opacity(0.18) : .clear))
        .contentShape(Rectangle())
    }
}

struct SearchView: View {
    @ObservedObject var state: PanelState
    @ObservedObject var lib: Library
    var onCopy: (_ index: Int, _ mode: Int) -> Void
    var onOpen: (_ index: Int) -> Void
    var onClose: () -> Void
    @FocusState private var focused: Bool

    private func move(_ d: Int) -> KeyPress.Result {
        guard !state.results.isEmpty else { return .ignored }
        state.selected = max(0, min(state.results.count - 1, state.selected + d))
        return .handled
    }

    var message: String {
        if let p = lib.problem { return p }
        if !lib.hasSources { return "Add your Zotero library, a PDF folder or notes in Settings, or try the sample library from the Help menu." }
        if lib.docs.isEmpty { return lib.indexing ? "Reading your library… \(lib.progressDone)/\(lib.progressTotal)" : "No documents indexed yet." }
        if state.query.trimmingCharacters(in: .whitespaces).count >= 3 { return "Nothing found. Try describing it differently." }
        return "Type what you remember, in your own words.\n\(lib.docs.count) documents searched on this Mac only."
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.magnifyingglass").font(.system(size: 20)).foregroundStyle(.secondary)
                TextField("Describe the passage you remember…", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .onSubmit { onCopy(state.selected, 0) }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) { onClose(); return .handled }
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        if press.modifiers.contains(.command) { onCopy(state.selected, 1); return .handled }
                        if press.modifiers.contains(.option) { onCopy(state.selected, 2); return .handled }
                        return .ignored
                    }
                    .onKeyPress(characters: CharacterSet(charactersIn: "o"), phases: .down) { press in
                        if press.modifiers.contains(.command) { onOpen(state.selected); return .handled }
                        return .ignored
                    }
            }
            .padding(.horizontal, 18).frame(height: 58)
            Divider()
            Group {
                if state.results.isEmpty {
                    VStack { Spacer(); Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center); Spacer() }
                        .frame(maxWidth: .infinity).padding(.horizontal, 30)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(state.results.enumerated()), id: \.element.id) { i, h in
                                    ResultRow(lib: lib, hit: h, selected: i == state.selected)
                                        .id(i)
                                        .onTapGesture(count: 2) { onCopy(i, 0) }
                                        .onTapGesture { state.selected = i }
                                }
                            }.padding(6)
                        }
                        .onChange(of: state.selected) { _, i in withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(i) } }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 14) {
                if !state.flash.isEmpty {
                    Label(state.flash, systemImage: "checkmark.circle.fill").foregroundStyle(Appearance.shared.success)
                } else {
                    Text("↩ quote + citation").foregroundStyle(.secondary)
                    Text("⌘↩ citation").foregroundStyle(.secondary)
                    if lib.format == "apa" { Text("⌥↩ narrative").foregroundStyle(.secondary) }
                    Text("⌘O show in window").foregroundStyle(.secondary)
                    Text("esc close").foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $lib.format) {
                    Text("APA 7").tag("apa"); Text("Pandoc").tag("pandoc"); Text("LaTeX").tag("latex")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            .font(.system(size: 11)).padding(.horizontal, 14).frame(height: 34)
        }
        .frame(width: 760, height: 470)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: state.focusTick) { _, _ in focused = true }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = .popover; v.blendingMode = .behindWindow; v.state = .active; return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private var hotKeyHandler: (() -> Void)?

// MARK: - App controller

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static weak var shared: AppController?

    let lib = Library.shared
    let panelState = PanelState()
    lazy var mainModel = MainModel(lib: lib)
    var statusItem: NSStatusItem!
    var panel: SearchPanel!
    var mainWindow: NSWindow?
    var settingsWindow: NSWindow?
    var hotKeyRef: EventHotKeyRef?
    var bag = Set<AnyCancellable>()
    var searchGeneration = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        AppController.shared = self
        Extract.useOCRia = UserDefaults.standard.bool(forKey:"useOCRia")
        Extract.readTables = UserDefaults.standard.bool(forKey: "readTables")
        buildMainMenu()
        Appearance.shared.apply()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"), let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: 22, height: 22); img.isTemplate = true
            img.accessibilityDescription = "Passage"
            statusItem.button?.image = img
        } else {
            statusItem.button?.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "Passage")
        }
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu

        buildPanel()
        registerHotKey()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        panelState.$query
            .debounce(for: .milliseconds(140), scheduler: RunLoop.main)
            .removeDuplicates()
            .sink { [weak self] q in self?.panelSearch(q) }
            .store(in: &bag)
        // progress next to the menu bar icon while indexing
        Publishers.CombineLatest3(lib.$indexing, lib.$progressDone, lib.$progressTotal)
            .receive(on: RunLoop.main)
            .sink { [weak self] indexing, done, total in
                self?.statusItem.button?.title = indexing && total > 0 && done < total ? " \(done)/\(total)" : ""
            }
            .store(in: &bag)

        let env0 = ProcessInfo.processInfo.environment
        lib.start()
        LiteratureNotes.shared.start(lib: lib)
        SpotlightIndex.shared.start(lib: lib)
        CalendarSync.shared.start(lib: lib)
        BibExport.shared.start(lib: lib)
        SampleLibrary.upgradeIfNeeded(lib: lib)
        if env0["PASSAGE_SHOW"] == nil && env0["PASSAGE_WINDOW_SECTION"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                Setup.shared.openOnFirstLaunch(lib: self.lib)
                Setup.shared.introducePrivacyIfNeeded()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { _ in Updater.shared.checkAutomaticallyIfDue() }

        let env = ProcessInfo.processInfo.environment
        if let q = env["PASSAGE_SHOW"] {   // used for testing the panel
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.showPanel(); self.panelState.query = q }
        } else {
            showMainWindow()
            if let q = env["PASSAGE_WINDOW_QUERY"] {   // used for testing the window
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { self.mainModel.section = .search; self.mainModel.query = q }
            }
            if let sec = env["PASSAGE_WINDOW_SECTION"] {   // used for testing: open a section with its first item
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    let m = self.mainModel
                    switch sec {
                    case "dashboard": m.section = .dashboard
                    case "papers": m.section = .papers; m.selectedDoc = self.lib.docs.first { !$0.isNote }?.id
                    case "copied": m.section = .copied; m.selectedCopy = self.lib.history.first?.id
                    case "map": m.section = .map
                    case "synthesis": m.section = .synthesis
                    case "highlights": m.section = .highlights; m.selectedHit = self.lib.annotations.first?.id
                    case "notes": m.section = .notes; m.selectedDoc = self.lib.docs.first { $0.isNote }?.id
                    case "settings": self.showSettings(); m.settingsCategory = env["PASSAGE_SETTINGS_CATEGORY"].flatMap(SettingsCategory.init(rawValue:))
                    case "updates": self.showUpdates()
                    case "appearance": m.settingsCategory = .appearance; m.section = .settings
                    case "ai": m.settingsCategory = .ai; m.section = .settings
                    case "setup": Setup.shared.open(at: env["PASSAGE_SETUP_STEP"].flatMap(Setup.Step.init(rawValue:)))
                    case "sample": SampleLibrary.install(lib: self.lib); m.section = .all
                    case "reading":
                        m.section = .reading
                        if env["PASSAGE_DEMO_DUE"] != nil {   // test data without asking for notification permission
                            let papers = self.lib.docs.filter { !$0.isNote }
                            for (i, d) in papers.prefix(4).enumerated() {
                                var e = Study.shared.entry(d.citekey)
                                e.status = i == 0 ? "reading" : "toRead"
                                e.due = Calendar.current.date(byAdding: .day, value: i == 3 ? -2 : i * 3 + 1, to: Date())
                                Study.shared.entries[d.citekey] = e
                            }
                        }
                        Study.shared.selected = self.lib.docs.first { !$0.isNote }?.citekey
                    case "matrix":
                        m.section = .matrix
                        if env["PASSAGE_FILL"] != nil { for d in self.lib.docs.filter({ !$0.isNote }).prefix(2) { Study.shared.fill(d) } }
                    case "drafts": m.section = .drafts; Drafts.shared.selected = Drafts.shared.items.first?.url
                        if env["PASSAGE_DRAFT_SELFTEST"] != nil {   // used for testing the Insert menu and the block round trip
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                let d = Drafts.shared
                                let sp = Manuscript.split(d.text)
                                let rt = Manuscript.join(sp.pairs, body: "\n\n" + Manuscript.markdown(Manuscript.blocks(sp.body)))
                                FileHandle.standardError.write("ROUNDTRIP \(rt == d.text ? "same" : "differs")\n\(rt)\n".data(using: .utf8)!)
                                let before = d.text
                                d.text += "\n\nUndo test."; d.undo()
                                let undone = d.text == before
                                d.redo()
                                let redone = d.text.hasSuffix("Undo test.") && d.dirty
                                d.save(); let saved = !d.dirty
                                d.text += " More."; d.revert()
                                FileHandle.standardError.write("UNDO \(undone) REDO \(redone) SAVE \(saved) REVERT \(d.text.hasSuffix("Undo test."))\n".data(using: .utf8)!)
                                d.text = Manuscript.setMeta(d.text, "affiliation", nil)
                                d.insertField("affiliation", "Department, University")
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                    d.insertMarkup("**", "**", "bold text")
                                    d.insert(" after")
                                    FileHandle.standardError.write("AFTER\n\(d.text)\n".data(using: .utf8)!)
                                }
                            }
                        }
                    case "litnote":   // used for testing: write the note for PASSAGE_NOTE_KEY into PASSAGE_NOTES_DIR
                        let notes = LiteratureNotes.shared
                        if let dir = env["PASSAGE_NOTES_DIR"] { notes.folder = dir }
                        m.section = .all
                        if let d = self.lib.docs.first(where: { $0.citekey == env["PASSAGE_NOTE_KEY"] }) {
                            m.selectedDoc = d.id
                            notes.write(d, lib: self.lib) { o in
                                FileHandle.standardError.write("LITNOTE \(o)\n".data(using: .utf8)!)
                                LiteratureNotes.report(o, model: m)
                            }
                        }
                    case "lookup":   // used for testing: Find Online for PASSAGE_NOTE_KEY; PASSAGE_LOOKUP_KEEP confirms after 8 s
                        m.section = .all
                        let key = env["PASSAGE_NOTE_KEY"] ?? ""
                        m.selectedDoc = self.lib.docs.first { $0.citekey == key }?.id
                        let lookup = ReferenceLookup.shared
                        lookup.propose(key, lib: self.lib, model: m)
                        if env["PASSAGE_LOOKUP_KEEP"] != nil {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                                guard let p = lookup.proposal else { return }
                                try? lookup.keep(p, lib: self.lib); lookup.proposal = nil
                                FileHandle.standardError.write("LOOKUP kept \(p.changes.map { $0.0 })\n".data(using: .utf8)!)
                            }
                        }
                    case "eventkit":   // used for testing Reminders and Calendar: PASSAGE_EK_STEP = on, dump, tick:<key>, clean
                        m.section = .reading
                        let s = CalendarSync.shared
                        func log(_ t: String) { FileHandle.standardError.write("EK \(t)\n".data(using: .utf8)!) }
                        switch env["PASSAGE_EK_STEP"] ?? "dump" {
                        case "on": s.setReminders(true); s.setCalendar(true)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { s.sync(); log("status \(s.status)\n\(s.dump())") }
                        case let t where t.hasPrefix("tick:"):
                            let key = String(t.dropFirst(5))
                            log("ticked \(s.tickForTest(key))")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                                log("study \(key) = \(Study.shared.entry(key).status)\n\(s.dump())")
                            }
                        case "clean":
                            Task {
                                _ = try? await s.store.requestFullAccessToReminders()
                                await MainActor.run { log("removed " + s.removeEverything()) }
                            }
                        default: s.sync(); log("status \(s.status)\n\(s.dump())")
                        }
                    case "ask":
                        m.section = .ask
                        if let q = env["PASSAGE_ASK"] { Assistant.shared.ask(q, lib: self.lib) }
                    default: m.section = .all; m.selectedDoc = self.lib.docs.first?.id
                    }
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow(); return true
    }

    // MARK: passage:// links (see PassageLink)

    private var pendingLinks: [URL] = []
    private var linkWait: AnyCancellable?

    /// Services menu (any app: select a sentence, then the app menu > Services > Find Passage in Passage): opens
    /// Quick Search with the selected text as the query. The text stays on this Mac.
    @objc func findPassage(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let raw = pboard.string(forType: .string) else { return }
        let text = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        DispatchQueue.main.async {
            self.showPanel()
            self.panelState.query = String(text.prefix(400))
        }
    }

    /// A result chosen in macOS Spotlight: its identifier is the passage:// link of the paper and page.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let url = URL(string: id), url.scheme?.lowercased() == PassageLink.scheme else { return false }
        handleLink(url)
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == PassageLink.scheme { handleLink(url) }
    }

    /// A link that arrives while the app is still starting waits until the library has been read.
    func handleLink(_ url: URL) {
        guard lib.loaded else {
            pendingLinks.append(url)
            if linkWait == nil {
                linkWait = lib.$loaded.filter { $0 }.first().receive(on: RunLoop.main).sink { [weak self] _ in
                    guard let self else { return }
                    let waiting = self.pendingLinks
                    self.pendingLinks = []; self.linkWait = nil
                    waiting.forEach { self.handleLink($0) }
                }
            }
            return
        }
        guard let action = PassageLink.parse(url) else {
            return linkProblem("Passage does not understand this link. Links start with passage://open, passage://search or passage://add-reading.", url)
        }
        let m = mainModel
        switch action {
        case .open(let key, let page):
            guard let doc = document(key) else { return linkProblem("No paper with the key \u{201C}\(key)\u{201D} is in your library.", url) }
            m.section = doc.isNote ? .notes : .all
            m.selectedDoc = doc.id
            showMainWindow()
            if let page, !doc.isNote {
                lib.pageIndex(docID: doc.id, page: page) { [weak self] i in
                    guard let self, self.mainModel.selectedDoc == doc.id else { return }
                    self.mainModel.docPage = i
                }
            }
        case .search(let q):
            m.section = .search
            m.query = q
            showMainWindow()
        case .addReading(let key, let due):
            guard let doc = document(key), !doc.isNote else { return linkProblem("No paper with the key \u{201C}\(key)\u{201D} is in your library.", url) }
            let study = Study.shared
            if study.entry(doc.citekey).status != "reading" { study.setStatus(doc.citekey, "toRead") }
            if let due { study.setDue(doc.citekey, due) }
            study.selected = doc.citekey
            m.section = .reading
            showMainWindow()
            m.show(flash: due.map { "On your reading list, due \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "On your reading list")
        }
    }

    /// A paper first, a note only when no paper has that key; exact key first, then ignoring case.
    func document(_ key: String) -> DocRow? {
        let exact = lib.docs.filter { $0.citekey == key }
        let found = exact.isEmpty ? lib.docs.filter { $0.citekey.caseInsensitiveCompare(key) == .orderedSame } : exact
        return found.first { !$0.isNote } ?? found.first
    }

    func linkProblem(_ message: String, _ url: URL) {
        showMainWindow()
        let a = NSAlert()
        a.messageText = "This link cannot be opened"
        a.informativeText = message + "\n\n" + String(url.absoluteString.prefix(300))
        if let w = mainWindow { a.beginSheetModal(for: w) } else { a.runModal() }
    }

    // MARK: main window

    @objc func showMainWindow() {
        if mainWindow == nil {
            let view = FirstClickHostingView(rootView: MainView(lib: lib, model: mainModel))
            // no bridging: the window keeps the name "Passage" and the sections name themselves in their own headers
            view.sceneBridgingOptions = []
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.contentView = view
            // The Reading Room draws its own bar under the title bar. An empty unified toolbar gives the bar its
            // height, so the close, minimise and zoom buttons sit on the bar's centre line.
            w.toolbar = NSToolbar(identifier: "PassageBar")
            w.toolbarStyle = .unified
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.title = "Passage"
            w.setFrameAutosaveName("PassageMain")
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            if let size = ProcessInfo.processInfo.environment["PASSAGE_WINDOW_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                w.setContentSize(NSSize(width: size[0], height: size[1])); w.center()   // used for screenshots
            }
            mainWindow = w
        }
        if let w = mainWindow { AppController.bringToFront(w) }
    }

    /// A menu bar app becomes a regular app while its window is open. macOS may not finish activating it in the
    /// same run loop turn as the policy change (and `activate(ignoringOtherApps:)` is only a request since
    /// macOS 14), which leaves the window in front but inactive: the next click then only activates it.
    /// So activate, then make sure again once the policy change has taken effect.
    static func bringToFront(_ w: NSWindow) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if !NSApp.isActive { NSRunningApplication.current.activate(options: [.activateAllWindows]) }
            if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
        }
    }

    /// Settings live in the main window, behind the gear in the top bar.
    @objc func showSettings() {
        showMainWindow()
        mainModel.settingsCategory = nil
        mainModel.section = .settings
    }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Passage: Find and Cite",
            .credits: NSAttributedString(string: "Find the passage you remember and cite it. Your library stays on your Mac; Settings > Privacy shows anything that can be sent.\nby Framewright",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    /// The Go menu: the sections in the order of the top bar (nil is a separator). Search and Dashboard have keys.
    static let sections: [(String, SidebarSection, String)?] = [
        ("Search", .search, "1"), ("Dashboard", .dashboard, "2"), nil,
        ("All Documents", .all, ""), ("Papers", .papers, ""), ("Notes", .notes, ""), nil,
        ("Highlights", .highlights, ""), ("Copied", .copied, ""), nil,
        ("Reading List", .reading, ""), ("Literature Matrix", .matrix, ""), ("Map of Works", .map, ""), ("Synthesis", .synthesis, ""), nil,
        ("Drafts", .drafts, ""), ("Ask Your Library", .ask, ""),
    ]

    @objc func goTo(_ sender: NSMenuItem) {
        guard AppController.sections.indices.contains(sender.tag), let entry = AppController.sections[sender.tag] else { return }
        showMainWindow()
        mainModel.section = entry.1
        if entry.1 == .search { mainModel.focusSearch += 1 }
    }

    @objc func trySample() { showMainWindow(); SampleLibrary.install(lib: lib); mainModel.section = .all }
    @objc func removeSample() { SampleLibrary.remove(lib: lib) }

    @objc func showUpdates() {
        showMainWindow()
        mainModel.settingsCategory = .updates
        mainModel.section = .settings
    }

    @objc func checkForUpdates() {
        showUpdates()
        Updater.shared.check(manual: true)
    }

    func windowWillClose(_ notification: Notification) {
        // back to a menu bar app (no Dock icon) once no regular window is left
        DispatchQueue.main.async {
            let open = [self.mainWindow, self.settingsWindow].contains { $0?.isVisible == true }
            if !open { NSApp.setActivationPolicy(.accessory) }
        }
    }

    func buildMainMenu() {
        let main = NSMenu()
        func item(_ title: String, _ action: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = target; return i
        }
        let appItem = NSMenuItem(); let app = NSMenu()
        app.addItem(item("About Passage", #selector(showAbout), "", target: self))
        #if !APPSTORE
        app.addItem(item("Check for Updates…", #selector(checkForUpdates), "", target: self))
        #endif
        app.addItem(.separator())
        app.addItem(item("Settings…", #selector(showSettings), ",", target: self))
        app.addItem(.separator())
        app.addItem(item("Hide Passage", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Quit Passage", #selector(NSApplication.terminate(_:)), "q"))
        appItem.submenu = app; main.addItem(appItem)

        let fileItem = NSMenuItem(); let file = NSMenu(title: "File")
        file.addItem(item("Quick Search", #selector(showPanel), " ", [.control, .option], target: self))
        file.addItem(item("Update Index", #selector(updateIndex), "r", target: self))
        file.addItem(.separator())
        file.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        fileItem.submenu = file; main.addItem(fileItem)

        let editItem = NSMenuItem(); let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        editItem.submenu = edit; main.addItem(editItem)

        // every section by name, for the keyboard and for anyone who does not want to open the bar's menus
        let goItem = NSMenuItem(); let go = NSMenu(title: "Go")
        for (i, entry) in AppController.sections.enumerated() {
            guard let entry else { go.addItem(.separator()); continue }
            let it = item(entry.0, #selector(goTo(_:)), entry.2, target: self)
            it.tag = i
            go.addItem(it)
        }
        goItem.submenu = go; main.addItem(goItem)

        let windowItem = NSMenuItem(); let window = NSMenu(title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Passage Library", #selector(showMainWindow), "0", target: self))
        windowItem.submenu = window; main.addItem(windowItem)

        let helpItem = NSMenuItem(); let help = NSMenu(title: "Help")
        help.addItem(item("Try Sample Library", #selector(trySample), "", target: self))
        help.addItem(item("Remove Sample Library", #selector(removeSample), "", target: self))
        helpItem.submenu = help; main.addItem(helpItem)
        NSApp.helpMenu = help
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    // MARK: panel

    func buildPanel() {
        panel = SearchPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 470),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: SearchView(
            state: panelState, lib: lib,
            onCopy: { [weak self] i, mode in self?.panelCopy(i, mode: mode) },
            onOpen: { [weak self] i in self?.openInWindow(i) },
            onClose: { [weak self] in self?.hidePanel() }))
    }

    func panelSearch(_ q: String) {
        searchGeneration += 1
        let gen = searchGeneration
        lib.search(q, limit: 8) { [weak self] hits in
            guard let self, gen == self.searchGeneration else { return }
            self.panelState.results = hits
            self.panelState.selected = 0
        }
    }

    @objc func togglePanel() { panel.isVisible ? hidePanel() : showPanel() }

    @objc func showPanel() {
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - 380, y: f.maxY - f.height * 0.22 - 470))
        }
        panelState.flash = ""
        panel.makeKeyAndOrderFront(nil)
        panelState.focusTick += 1
    }

    func hidePanel() { panel.orderOut(nil) }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel { hidePanel() }
    }

    func panelCopy(_ i: Int, mode: Int) {
        guard panelState.results.indices.contains(i) else { return }
        panelState.flash = lib.copy(panelState.results[i], mode: mode)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            self.hidePanel()
            self.lib.pasteIntoFrontApp()
        }
    }

    /// Command-O in the panel: the same search in the main window, with the passage shown on its page.
    func openInWindow(_ i: Int) {
        guard panelState.results.indices.contains(i) else { return }
        let hit = panelState.results[i]
        hidePanel()
        mainModel.section = .search
        mainModel.query = panelState.query
        mainModel.results = panelState.results
        mainModel.searched = true
        mainModel.selectedHit = hit.id
        showMainWindow()
    }

    // MARK: hot key (Control-Option-Space unless changed in Settings)

    private var hotKeyInstalled = false

    func registerHotKey() {
        hotKeyHandler = { [weak self] in self?.togglePanel() }
        if !hotKeyInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { hotKeyHandler?() }
                return noErr
            }, 1, &spec, nil, nil)
            hotKeyInstalled = true
        }
        if let r = hotKeyRef { UnregisterEventHotKey(r); hotKeyRef = nil }
        let key = QuickSearchKey.shared.spec
        let id = EventHotKeyID(signature: OSType(0x50534753), id: 1)
        let status = RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        DispatchQueue.main.async { QuickSearchKey.shared.registerFailed = status != noErr }
    }

    // MARK: menu bar menu

    @objc func openReading(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        handleLink(PassageLink.open(key: key))
    }

    @objc func updateIndex() { lib.startIndexing() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(NSMenuItem(title: "Open Passage", action: #selector(showMainWindow), keyEquivalent: ""))
        let search = NSMenuItem(title: "Quick Search", action: #selector(showPanel), keyEquivalent: " ")
        let m = QuickSearchKey.shared.spec.modifiers
        var mask: NSEvent.ModifierFlags = []
        if m & HotKeySpec.control != 0 { mask.insert(.control) }
        if m & HotKeySpec.option != 0 { mask.insert(.option) }
        if m & HotKeySpec.shift != 0 { mask.insert(.shift) }
        if m & HotKeySpec.cmd != 0 { mask.insert(.command) }
        search.keyEquivalentModifierMask = mask
        menu.addItem(search)
        // readings that are due today or late (from the reading plan)
        let due = Study.shared.entries.filter { $0.value.status != "done" && ($0.value.due.map { StudyBook.daysLeft($0) <= 0 } ?? false) }
            .compactMap { k, e in lib.docs.first(where: { $0.citekey == k }).map { ($0, e) } }
            .sorted { ($0.1.due ?? .distantFuture) < ($1.1.due ?? .distantFuture) }
        if !due.isEmpty {
            menu.addItem(.separator())
            let head = NSMenuItem(title: "Reading for today", action: nil, keyEquivalent: ""); head.isEnabled = false
            menu.addItem(head)
            for (d, e) in due.prefix(5) {
                let t = d.title.count > 48 ? String(d.title.prefix(47)) + "\u{2026}" : d.title
                let item = NSMenuItem(title: "\(t)  \u{00B7}  \(e.due.map { StudyBook.dueText($0) } ?? "")", action: #selector(openReading(_:)), keyEquivalent: "")
                item.representedObject = d.citekey
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let info = NSMenuItem(title: lib.docs.isEmpty ? "Library: empty" : "Library: \(lib.docs.count) documents, \(lib.passageCount) passages",
                              action: nil, keyEquivalent: "")
        info.isEnabled = false; menu.addItem(info)
        let last = NSMenuItem(title: lib.indexing ? "Updating… \(lib.progressDone)/\(lib.progressTotal)" : lib.lastSummary, action: nil, keyEquivalent: "")
        last.isEnabled = false; menu.addItem(last)
        menu.addItem(NSMenuItem(title: "Update Index Now", action: lib.indexing ? nil : #selector(updateIndex), keyEquivalent: ""))
        menu.addItem(.separator())
        #if !APPSTORE
        menu.addItem(NSMenuItem(title: Updater.shared.available.map { "Update to \($0)…" } ?? "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: ""))
        #endif
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit Passage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
    }
}

enum PassageApp {
    static func run() -> Never {
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
        exit(0)
    }
}


/// SwiftUI content that reacts to the first click even when its window is not active yet, so a button or
/// sidebar row does not need a second click after switching from another app (as in Finder and Xcode).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
