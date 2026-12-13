import SwiftUI
import AppKit

/// A step by step setup. Every step can be skipped, the whole wizard can be left at any time, and the sidebar
/// shows how much of the setup is done. A step counts as done when its setting is in place (a library folder
/// chosen, the AI helper decided, and so on) or when the user confirmed it with Next.
final class Setup: ObservableObject {
    static let shared = Setup()

    enum Step: String, CaseIterable, Identifiable {
        case welcome, privacy, library, notes, references, citations, quickSearch, ai, connect, drafts, finish
        var id: String { rawValue }
        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .privacy: return "Privacy"
            case .library: return "Your library"
            case .notes: return "Your notes"
            case .references: return "Reference details"
            case .citations: return "Citation style"
            case .quickSearch: return "Quick search"
            case .ai: return "AI helper"
            case .connect: return "Claude and ChatGPT"
            case .drafts: return "Drafts"
            case .finish: return "All set"
            }
        }
        var icon: String {
            switch self {
            case .welcome: return "hand.wave"
            case .privacy: return "hand.raised"
            case .library: return "books.vertical"
            case .notes: return "note.text"
            case .references: return "text.book.closed"
            case .citations: return "quote.bubble"
            case .quickSearch: return "command"
            case .ai: return "sparkles"
            case .connect: return "puzzlepiece.extension"
            case .drafts: return "square.and.pencil"
            case .finish: return "checkmark.seal"
            }
        }
        /// Welcome and finish are pages, not settings, so they do not count towards the percentage.
        var counts: Bool { self != .welcome && self != .finish }
    }

    static var steps: [Step] {
        #if APPSTORE
        return Step.allCases.filter { $0 != .connect }
        #else
        return Step.allCases
        #endif
    }

    private let d = UserDefaults.standard
    @Published var showing = false
    @Published var current: Step = .welcome
    @Published private(set) var confirmed: Set<String> { didSet { d.set(Array(confirmed), forKey: "setup.confirmed") } }
    @Published private(set) var skipped: Set<String> { didSet { d.set(Array(skipped), forKey: "setup.skipped") } }

    private init() {
        confirmed = Set(d.stringArray(forKey: "setup.confirmed") ?? [])
        skipped = Set(d.stringArray(forKey: "setup.skipped") ?? [])
    }

    func isDone(_ s: Step, lib: Library = .shared) -> Bool {
        if confirmed.contains(s.rawValue) { return true }
        switch s {
        case .library: return lib.pdfFolder != nil || lib.zoteroDir != nil
        case .notes: return lib.notesFolder != nil
        case .references: return lib.bibFile != nil || lib.zoteroDir != nil
        case .ai: return Assistant.shared.provider != .off
        case .connect: return MCPInstall.pointsHere(MCPInstall.claudeCommand()) || MCPInstall.pointsHere(MCPInstall.codexCommand())
        #if !APPSTORE
        case .privacy: return Updater.shared.decided
        #endif
        default: return false
        }
    }
    func isSkipped(_ s: Step) -> Bool { skipped.contains(s.rawValue) && !isDone(s) }

    var counted: [Step] { Self.steps.filter(\.counts) }
    var percent: Int {
        let c = counted
        return c.isEmpty ? 100 : Int((Double(c.filter { isDone($0) }.count) / Double(c.count) * 100).rounded())
    }

    func open(at step: Step? = nil) {
        current = step ?? Self.steps.first { $0.counts && !isDone($0) && !isSkipped($0) } ?? Self.steps.first { $0.counts && !isDone($0) } ?? .welcome
        showing = true
    }

    /// First launch with nothing set up: offer the wizard once.
    func openOnFirstLaunch(lib: Library) {
        guard !d.bool(forKey: "setup.offered"), !lib.hasSources else { return }
        d.set(true, forKey: "setup.offered")
        open(at: .welcome)
    }

    /// People updating from 0.5 never saw the Privacy step and their update checks were on without asking.
    /// Show them that step once; until they choose, nothing is checked (`Updater.autoCheck` is off by default).
    func introducePrivacyIfNeeded() {
        guard !d.bool(forKey: "privacy.introduced"), !showing else { return }
        d.set(true, forKey: "privacy.introduced")
        open(at: .privacy)
    }

    private var index: Int { Self.steps.firstIndex(of: current) ?? 0 }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { current == Self.steps.last }

    func next() {
        if current == .privacy {   // Continue saves the switches as they are: off stays off, and counts as a choice
            d.set(true, forKey: "privacy.introduced")
            #if !APPSTORE
            if !Updater.shared.decided { Updater.shared.autoCheck = false }
            #endif
        }
        if current.counts { confirmed.insert(current.rawValue); skipped.remove(current.rawValue) }
        advance()
    }
    func skip() {
        if current.counts && !isDone(current) { skipped.insert(current.rawValue) }
        advance()
    }
    func back() { if index > 0 { current = Self.steps[index - 1] } }
    func leave() { showing = false }
    private func advance() {
        if isLast { showing = false } else { current = Self.steps[index + 1] }
        objectWillChange.send()
    }
    func reset() { confirmed = []; skipped = []; current = .welcome }
}

// MARK: - Sidebar row

struct SetupProgressRing: View {
    let percent: Int
    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(percent >= 100 ? Appearance.shared.success : Appearance.shared.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if percent >= 100 { Image(systemName: "checkmark").font(.system(size: 7, weight: .bold)).foregroundStyle(Appearance.shared.success) }
        }
        .frame(width: 16, height: 16)
        .animation(.spring(response: 0.4, dampingFraction: 1), value: percent)
    }
}

struct SetupRow: View {
    @ObservedObject var setup = Setup.shared
    @ObservedObject var lib: Library
    @ObservedObject var ai = Assistant.shared
    var body: some View {
        Button { setup.open() } label: {
            HStack(spacing: 8) {
                SetupProgressRing(percent: setup.percent).frame(width: 18)
                Text("Setup")
                Spacer()
                Text("\(setup.percent)%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Set up Passage step by step. Every step can be skipped.")
    }
}

// MARK: - Wizard

struct SetupWizardView: View {
    @ObservedObject var setup = Setup.shared
    @ObservedObject var lib: Library
    @ObservedObject var ai = Assistant.shared
    @ObservedObject var updater = Updater.shared
    @State private var tick = 0

    var body: some View {
        let _ = tick
        HStack(spacing: 0) {
            // step list
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    SetupProgressRing(percent: setup.percent)
                    Text("Setup \(setup.percent)%").font(.headline)
                }
                .padding(.bottom, 10)
                ForEach(Setup.steps) { s in
                    Button { setup.current = s } label: {
                        HStack(spacing: 8) {
                            Image(systemName: statusIcon(s)).foregroundStyle(statusColor(s)).frame(width: 16)
                            Text(s.title).foregroundStyle(s == setup.current ? .primary : .secondary)
                            Spacer()
                        }
                        .padding(.vertical, 5).padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(s == setup.current ? Appearance.shared.accent.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(16)
            .frame(width: 210)
            .background(.quaternary.opacity(0.35))

            // step content
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: setup.current.icon).font(.title2).foregroundStyle(Appearance.shared.accent)
                    Text(setup.current.title).font(.title2.weight(.semibold))
                    Spacer()
                    if setup.current.counts && setup.isDone(setup.current) {
                        Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(Appearance.shared.success).font(.callout)
                    }
                }
                .padding(.bottom, 14)
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }
                Divider().padding(.vertical, 10)
                HStack {
                    Button("Leave Setup") { setup.leave() }
                        .help("Close the setup. Your progress is kept; open it again from Setup in Settings.")
                    Spacer()
                    if !setup.isFirst { Button("Back") { setup.back() } }
                    if setup.current.counts { Button("Skip") { setup.skip() }.help("Leave this step for later") }
                    Button(setup.isLast ? "Finish" : (setup.current == .welcome ? "Start" : "Next")) { setup.next() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
        }
        .frame(width: 720, height: 500)
        // only this Mac is looked at (Apple Intelligence, Ollama and LM Studio on localhost); nothing goes online
        .onChange(of: setup.current) { _, step in if step == .ai { ai.detect() } }
        .onAppear { if setup.current == .ai { ai.detect() } }
    }

    func statusIcon(_ s: Setup.Step) -> String {
        if !s.counts { return s == .welcome ? "hand.wave" : "flag.checkered" }
        if setup.isDone(s) { return "checkmark.circle.fill" }
        if setup.isSkipped(s) { return "arrow.uturn.right.circle" }
        return "circle"
    }
    func statusColor(_ s: Setup.Step) -> Color {
        if !s.counts { return .secondary }
        if setup.isDone(s) { return Appearance.shared.success }
        if setup.isSkipped(s) { return .orange }
        return .secondary
    }

    func refresh() { tick += 1 }

    var onMacText: String {
        let found = [AIProvider.apple, .ollama, .lmstudio].filter { ai.ready[$0]?.ok == true }.map(\.label)
        return found.isEmpty ? "Apple Intelligence, Ollama or LM Studio. None is ready on this Mac yet."
                             : "Free and private. Found: " + found.joined(separator: ", ") + "."
    }

    /// Picks the first helper on this Mac that is ready; Ollama models on ollama.com are never picked here.
    func chooseOnMac() {
        if let p = [AIProvider.apple, .ollama, .lmstudio].first(where: { ai.ready[$0]?.ok == true }) {
            ai.provider = p
        } else {
            let a = NSAlert()
            a.messageText = "No AI on this Mac is ready yet"
            a.informativeText = "Turn on Apple Intelligence in System Settings, or install Ollama or LM Studio and download a model. Then choose On this Mac again."
            a.runModal()
        }
    }

    func text(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    func pathRow(_ title: String, _ value: String?, _ choose: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(value.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not set").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(value == nil ? "Choose…" : "Change…") { choose(); refresh() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    @ViewBuilder var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch setup.current {
            case .welcome:
                text("Passage finds the passage you half remember in your own papers and notes, by meaning, and copies it with an APA 7 citation and page number. Finding and citing work on this Mac, without going online.")
                text("This setup takes a few minutes. Every step can be skipped and you can leave at any time; the ring next to Setup in Settings shows what is still open.")
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Setup.steps.filter(\.counts)) { s in Label(s.title, systemImage: s.icon).font(.callout) }
                }
            case .library:
                text("Where are your papers? Choose your Zotero data folder (it contains zotero.sqlite), a folder of PDFs, or both. Scanned PDFs are read with text recognition on this Mac.")
                pathRow("Zotero library", lib.zoteroDir) { lib.chooseZotero() }
                pathRow("PDF folder", lib.pdfFolder) { lib.choosePDFFolder() }
                HStack {
                    text("No papers at hand? Try a small fictional sample library.")
                    Spacer()
                    if SampleLibrary.isInstalled { Label("Sample in use", systemImage: "graduationcap").font(.callout) }
                    else { Button("Use Sample Library") { SampleLibrary.install(lib: lib); refresh() } }
                }
                if lib.indexing { ProgressView(value: Double(lib.progressDone), total: Double(max(lib.progressTotal, 1))) { Text("Reading your library…").font(.caption) } }
            case .notes:
                text("Your own notes are searched too: Word, RTF, OpenDocument, Markdown and text files in one folder (subfolders included).")
                pathRow("Notes folder", lib.notesFolder) { lib.chooseNotes() }
            case .references:
                text("For a complete reference list Passage needs initials, journal, volume, pages and DOI. They come from Zotero, or from a BibTeX file exported from Zotero, Mendeley or EndNote. Any .bib file in your PDF folder is read as well.")
                pathRow("BibTeX file", lib.bibFile) { lib.chooseBibFile() }
                if lib.zoteroDir != nil { Label("Zotero provides the details already.", systemImage: "checkmark").font(.callout).foregroundStyle(Appearance.shared.success) }
            case .citations:
                text("How copied citations look. You can change this at any time in Settings.")
                Picker("Style", selection: $lib.format) {
                    Text("APA 7   (Smith & Lee, 2021, p. 5)").tag("apa")
                    Text("Pandoc   [@key, p. 5]").tag("pandoc")
                    Text("LaTeX   \\cite[p.~5]{key}").tag("latex")
                }
                .pickerStyle(.radioGroup)
                #if !APPSTORE
                Toggle("Paste automatically after copying (needs Accessibility access)", isOn: $lib.autoPaste)
                    .onChange(of: lib.autoPaste) { _, _ in lib.requestAccessibilityIfNeeded() }
                #endif
            case .quickSearch:
                text("Press \(QuickSearchKey.shared.spec.name) in any app (you can change it in Settings), for example in Word while you write. A small panel opens: type what you remember, press Return to copy the passage with its citation, Command-Return for the citation only.")
                HStack {
                    Image(systemName: "command").font(.largeTitle).foregroundStyle(Appearance.shared.accent)
                    Text(QuickSearchKey.shared.spec.name.replacingOccurrences(of: "-", with: "  ")).font(.title3.monospaced())
                }
                .padding(.vertical, 6)
                Button("Try It Now") { AppController.shared?.showPanel() }
            case .ai:
                text("Optional. The AI helper answers questions from your own passages and fills the literature matrix. Searching and citing work without it, so it is fine to start without and decide later.")
                HStack(alignment: .top, spacing: 10) {
                    OptionCard(icon: "nosign", title: "No AI for now", subtitle: "Recommended to start. Nothing is sent anywhere.",
                               selected: ai.provider == .off, minHeight: 120) { ai.provider = .off }
                    OptionCard(icon: "laptopcomputer", title: "On this Mac", subtitle: onMacText,
                               selected: ai.provider.method == .onMac, minHeight: 120) { chooseOnMac() }
                    OptionCard(icon: "building.2", title: "A company", subtitle: "Anthropic, OpenAI, Google and others, with your plan or a key. Passage asks before anything is sent.",
                               selected: ai.provider.method == .plan || ai.provider.method == .apiKey, minHeight: 120) {
                        setup.leave()
                        AppController.shared?.showSettings()
                        AppController.shared?.mainModel.settingsCategory = .ai
                    }
                }
                if ai.provider != .off {
                    Label("\(ai.provider.label)" + (ai.recipient.map { ", sends to \($0)" } ?? ", nothing leaves this Mac")
                          + ". Details are in Settings > AI Helper.", systemImage: "checkmark.circle")
                        .font(.callout).foregroundStyle(Appearance.shared.success)
                }
            case .connect:
                text("Use Passage inside Claude Desktop or the ChatGPT app with your own plan: they call Passage to search your library and quote only what it returns.")
                Form { MCPSettingsSection() }.formStyle(.grouped).frame(height: 260)
            case .drafts:
                text("Drafts are Markdown files with citations from your library, exported as an APA 7 PDF or a Word document. Choose where they are kept, or keep the default.")
                pathRow("Drafts folder", Drafts.shared.folder.path) { Drafts.shared.chooseFolder() }
            case .privacy:
                PrivacyIntro(ai: ai, updater: updater) { setup.current = .ai }
            case .finish:
                if setup.percent >= 100 {
                    text("Everything is set up. Press \(QuickSearchKey.shared.spec.name) in any app to find a passage.")
                } else {
                    text("Setup is \(setup.percent)% done. The steps marked open or skipped can be finished later from Setup in Settings.")
                    ForEach(Setup.steps.filter { $0.counts && !setup.isDone($0) }) { s in
                        Button { setup.current = s } label: { Label(s.title, systemImage: setup.isSkipped(s) ? "arrow.uturn.right.circle" : "circle") }
                            .buttonStyle(.link)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
