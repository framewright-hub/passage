import UniformTypeIdentifiers
import SwiftUI
import AppKit

// MARK: - Shared pieces

/// A card in the style of the AI helper: icon, title, short explanation, optional controls.
/// With an action the whole card is a choice and shows as selected; without one it is a panel with its own buttons.
struct OptionCard<Accessory: View>: View {
    let icon: String
    let title: String
    var subtitle: String = ""
    var selected = false
    var done = false
    var minHeight: CGFloat = 96
    var action: (() -> Void)? = nil
    @ViewBuilder var accessory: () -> Accessory

    @ViewBuilder var body: some View {
        let look = Appearance.shared
        let card = VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon).font(.title3).foregroundStyle(selected ? look.accent : .secondary)
                Spacer()
                if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Appearance.shared.success) }
            }
            Text(title).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
            if !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            accessory()
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? look.accent.opacity(0.12) : Color.secondary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? look.accent : Color.secondary.opacity(0.2), lineWidth: selected ? 2 : 1))

        if let action {
            Button(action: action) { card.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else {
            card
        }
    }
}

extension OptionCard where Accessory == EmptyView {
    init(icon: String, title: String, subtitle: String = "", selected: Bool = false, done: Bool = false,
         minHeight: CGFloat = 96, action: (() -> Void)? = nil) {
        self.init(icon: icon, title: title, subtitle: subtitle, selected: selected, done: done,
                  minHeight: minHeight, action: action, accessory: { EmptyView() })
    }
}

/// The coloured square used for a settings category, as in System Settings.
struct CategoryIcon: View {
    let category: SettingsCategory
    var size: CGFloat = 34
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(category.color.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: category.icon).font(.system(size: size * 0.48, weight: .medium)).foregroundStyle(.white))
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 1), value: configuration.isPressed)
    }
}

struct KeyCap: View {
    let symbol: String
    let name: String
    var body: some View {
        VStack(spacing: 2) {
            Text(symbol).font(.system(size: 20, weight: .medium))
            Text(name).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(minWidth: 64, minHeight: 52)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.35)))
        .shadow(color: .black.opacity(0.12), radius: 0, y: 1.5)
    }
}

// MARK: - Category facts

extension SettingsCategory {
    var subtitle: String {
        switch self {
        case .library: return "Zotero, PDFs, notes and the drafts folder."
        case .citations: return "Citation style and what happens after copying."
        case .ai: return "Optional helper on your Mac, your plan or a key."
        case .privacy: return "What can leave this Mac, and how to stop it."
        case .appearance: return "Style, reading surface, text size."
        case .quickSearch: return "Search over the app you are writing in."
        case .index: return "What Passage has read, and where it keeps it."
        case .updates: return "New versions of Passage."
        case .about: return "Version, privacy and who made it."
        }
    }
    var color: Color {
        switch self {
        case .library: return .blue
        case .citations: return .orange
        case .ai: return .purple
        case .privacy: return .blue
        case .appearance: return .indigo
        case .quickSearch: return .gray
        case .index: return .teal
        case .updates: return .green
        case .about: return Color(white: 0.45)
        }
    }
}

// MARK: - Root

struct SettingsRoot: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    var body: some View {
        Group {
            if let c = model.settingsCategory {
                SettingsPage(lib: lib, model: model, category: c).id(c)
            } else {
                SettingsHome(lib: lib, model: model)
            }
        }
        .navigationTitle(model.settingsCategory?.title ?? "Settings")
    }
}

struct SettingsHome: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var ai = Assistant.shared
    @ObservedObject var look = Appearance.shared
    @ObservedObject var updater = Updater.shared

    enum State { case ok, attention, neutral, new }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Settings").font(look.title(34, .medium))
                Text("Choose a tile to change it. Everything here is stored on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
                // the state of the index and the setup guide, which the sidebar used to hold
                HStack(alignment: .top, spacing: 14) {
                    IndexStatus(lib: lib).frame(maxWidth: 360)
                    SetupRow(lib: lib).frame(maxWidth: 220)
                        .background(RoundedRectangle(cornerRadius: 8).fill(look.styled ? look.palette.card : Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(look.line))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 360), spacing: 14)], alignment: .leading, spacing: 14) {
                    ForEach(SettingsCategory.shown) { tile($0) }
                }
            }
            .padding(28)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    func tile(_ c: SettingsCategory) -> some View {
        let s = status(c)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 1)) { model.settingsCategory = c }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    CategoryIcon(category: c, size: 36)
                    Spacer()
                    badge(s.1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.title).font(.headline)
                    Text(c.subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Divider()
                HStack(spacing: 6) {
                    Text(s.0).font(.callout).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .help("Open \(c.title)")
    }

    @ViewBuilder func badge(_ s: State) -> some View {
        switch s {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Appearance.shared.success).help("Set up")
        case .attention: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).help("Needs attention")
        case .new:
            Text("New").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(look.tint)).foregroundStyle(.white)
        case .neutral: EmptyView()
        }
    }

    /// The line at the bottom of each tile: what is set now.
    func status(_ c: SettingsCategory) -> (String, State) {
        switch c {
        case .library:
            var parts: [String] = []
            if lib.zoteroDir != nil { parts.append("Zotero") }
            if lib.pdfFolder != nil { parts.append(SampleLibrary.isInstalled ? "Sample library" : "PDF folder") }
            if lib.notesFolder != nil { parts.append("notes") }
            if lib.bibFile != nil { parts.append("BibTeX") }
            if parts.isEmpty { return ("Nothing added yet", .attention) }
            let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
            return (list.prefix(1).uppercased() + list.dropFirst(), .ok)
        case .citations:
            return (lib.format == "pandoc" ? "Pandoc" : lib.format == "latex" ? "LaTeX" : "APA 7", .neutral)
        case .ai:
            if ai.provider == .off { return ("Off", .neutral) }
            let ok = ai.ready[ai.provider]?.ok
            return (ai.provider.label + (ok == true ? ", ready" : ""), ok == false ? .attention : ok == true ? .ok : .neutral)
        case .privacy:
            let n = PrivacySettings.active.count
            return n == 0 ? ("Sends nothing", .ok) : ("\(n) can send data", .neutral)
        case .appearance:
            return ("\(look.palette.name), \(Int(look.textSize)) pt", .neutral)
        case .quickSearch:
            return (QuickSearchKey.shared.spec.name, .neutral)
        case .index:
            if lib.indexing { return ("Reading \(lib.progressDone) of \(lib.progressTotal)", .neutral) }
            return ("\(lib.docs.count) documents, \(lib.passageCount.formatted()) passages", lib.problem == nil ? .neutral : .attention)
        case .updates:
            if let v = updater.available { return ("Passage \(v) is available", .new) }
            return (updater.autoCheck ? "Checked once a day" : "Checked when you ask", .neutral)
        case .about:
            return ("Version \(appVersion)", .neutral)
        }
    }
}

// MARK: - One category

struct SettingsPage: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    let category: SettingsCategory

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 1)) { model.settingsCategory = nil }
                } label: {
                    Label("All Settings", systemImage: "chevron.left").font(.callout)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back to all settings (Command-[)")
                HStack(spacing: 14) {
                    CategoryIcon(category: category, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.title).font(.title2.weight(.semibold))
                        Text(category.subtitle).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 4)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity)

            Form { content }
                .formStyle(.grouped)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder var content: some View {
        switch category {
        case .library: LibrarySettings(lib: lib)
        case .citations: CitationSettings(lib: lib)
        case .ai:
            AISettingsSection(ai: Assistant.shared)
            #if !APPSTORE
            MCPSettingsSection()
            #endif
        case .privacy: PrivacySettings(lib: lib, model: model)
        case .appearance: AppearanceSettings()
        case .quickSearch: QuickSearchSettings()
        case .index: IndexSettings(lib: lib)
        case .updates:
            #if !APPSTORE
            UpdatesPane()
            #else
            EmptyView()
            #endif
        case .about: AboutSettings(model: model)
        }
    }
}

// MARK: - Library

struct LibrarySettings: View {
    @ObservedObject var lib: Library
    @ObservedObject var drafts = Drafts.shared
    @ObservedObject var notes = LiteratureNotes.shared
    @ObservedObject var lookup = ReferenceLookup.shared
    @ObservedObject var sync = CalendarSync.shared
    @ObservedObject var ai = Assistant.shared
    @ObservedObject var organizer = Organizer.shared

    var body: some View {
        SwiftUI.Section("Where your reading is") {
            Text("Add what you have. Passage reads it on this Mac and keeps your files as they are.")
                .font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    source("Zotero library", "Papers, highlights and reference details.", lib.zoteroDir, "books.vertical",
                           choose: lib.chooseZotero) { lib.zoteroDir = nil; lib.startIndexing() }
                    source("PDF folder", "Any folder of PDFs, scans included.", lib.pdfFolder, "doc.richtext", organize: .pdf,
                           choose: lib.choosePDFFolder) { lib.pdfFolder = nil; lib.startIndexing() }
                }
                HStack(alignment: .top, spacing: 10) {
                    source("Notes folder", "Word, RTF, OpenDocument, Markdown or text.", lib.notesFolder, "note.text", organize: .notes,
                           choose: lib.chooseNotes) { lib.notesFolder = nil; lib.startIndexing() }
                    source("BibTeX file", "Full reference details for APA.", lib.bibFile, "text.book.closed",
                           choose: lib.chooseBibFile) { lib.bibFile = nil }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Folders Passage must not read", systemImage: "hand.raised").font(.callout.weight(.medium))
                    Spacer()
                    Button("Add Folder\u{2026}") { lib.excludeFolder() }.controlSize(.small)
                }
                if lib.excludedFolders.isEmpty {
                    Text("None. Use this for interview transcripts, case files or anything under an ethics approval (IRB). Passage skips them, and removes what it already read from them at the next update.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(lib.excludedFolders, id: \.self) { f in
                        HStack {
                            Image(systemName: "folder.badge.minus").foregroundStyle(.secondary)
                            Text((f as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Read Again") { lib.stopExcluding(f) }.controlSize(.small)
                        }
                        .font(.callout)
                    }
                }
            }
            .padding(.vertical, 4)
            LabeledContent("Works with full reference data", value: "\(lib.refs.values.filter { $0.source != "index" }.count)")
            Toggle("Find Online without asking each time (sends only a paper's DOI, or its title, first author and year, to Crossref)", isOn: $lookup.allowed)
                .font(.caption).toggleStyle(.checkbox)
            if lookup.count > 0 {
                HStack {
                    Text("Details looked up at Crossref for \(lookup.count) \(lookup.count == 1 ? "work" : "works"). They fill empty fields only.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove Looked-up Details", role: .destructive) { lookup.removeAll(lib: lib) }.controlSize(.small)
                }
            }
            Text("Scanned PDFs are read with text recognition on this Mac. Initials, journal, volume, pages and DOI come from Zotero, the BibTeX file and any .bib file in the PDF folder.")
                .font(.caption).foregroundStyle(.secondary)
            Text(ai.provider == .off
                 ? "Organize with AI sorts the files of the PDF folder or the notes folder into topic folders. Turn on the AI helper first (Settings > AI Helper)."
                 : "Organize with AI proposes topic folders for the files in the PDF folder or the notes folder. You see the proposal first; files are only moved, and the move can be undone here.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $organizer.open) { OrganizeSheet(o: organizer, lib: lib) }
        SwiftUI.Section("Writing") {
            HStack(alignment: .top, spacing: 10) {
                source("Drafts folder", "Where your Markdown drafts are saved.", drafts.folder.path, "square.and.pencil",
                       removeTitle: "Reset", choose: { drafts.chooseFolder() }) { drafts.resetFolder() }
                OptionCard(icon: "graduationcap", title: "Sample library",
                           subtitle: "A made-up doctoral project in forensic psychology: 26 papers, notes, highlights filed under thesis chapters, three drafts, a reading plan and a synthesis table. Removing it removes all of it.",
                           done: SampleLibrary.isInstalled, minHeight: 128) {
                    HStack {
                        if SampleLibrary.isInstalled {
                            Button("Remove Sample Library") { SampleLibrary.remove(lib: lib) }
                        } else {
                            Button("Try Sample Library") { SampleLibrary.install(lib: lib) }
                        }
                    }
                    .controlSize(.small).padding(.top, 2)
                }
            }
            ResetDataCard(lib: lib)
            OptionCard(icon: "note.text.badge.plus", title: "Literature notes for Obsidian",
                       subtitle: "One Markdown note per paper, written when you press Literature Note on a paper: reference, links back to Passage and Zotero, reading status, matrix and highlights with their pages. Your own text below the Passage part is never changed.",
                       done: notes.folder != nil, minHeight: 128) {
                Text(notes.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen: choose your Obsidian vault or a folder in it")
                    .font(.caption).foregroundStyle(notes.folder == nil ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle).help(notes.folder ?? "")
                HStack(spacing: 6) {
                    Button(notes.folder == nil ? "Choose…" : "Change…") { notes.chooseFolder() }
                    if notes.folder != nil {
                        Button("Update Notes Now") { notes.updateAll(lib: lib) }
                        Button("Remove", role: .destructive) { notes.forgetFolder() }
                            .help("Passage stops writing to this folder. The notes stay where they are.")
                    }
                }
                .controlSize(.small).padding(.top, 2)
                if notes.folder != nil {
                    Toggle("Keep existing notes up to date when highlights, the reading list or the matrix change", isOn: $notes.keepUpdated)
                        .font(.caption).toggleStyle(.checkbox)
                }
                if !notes.status.isEmpty { Text(notes.status).font(.caption).foregroundStyle(.secondary) }
            }
        }
        SwiftUI.Section("Reminders and Calendar") {
            Text("Your reading plan and deadlines on your iPhone and next to your other appointments. Passage changes only the reminders and events it made.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "checklist", title: "Reminders",
                           subtitle: "Reading due dates and draft deadlines as reminders at 9:00, with a link back to Passage. Ticking off a reading reminder marks the paper as read.",
                           done: sync.remindersOn, minHeight: 150) {
                    Toggle("Use Reminders", isOn: Binding(get: { sync.remindersOn }, set: { sync.setReminders($0) }))
                    if sync.remindersOn {
                        Picker("List", selection: Binding(get: { sync.listID ?? "" }, set: { sync.listID = $0; sync.sync() })) {
                            ForEach(sync.lists, id: \.calendarIdentifier) { Text("\($0.title) (\(CalendarSync.account($0).name))").tag($0.calendarIdentifier) }
                        }
                        .controlSize(.small)
                        Text(sync.account(listID: sync.listID).note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                OptionCard(icon: "calendar", title: "Calendar",
                           subtitle: "Draft deadlines as all-day events in the calendar you choose, next to meetings with your supervisor.",
                           done: sync.calendarOn, minHeight: 150) {
                    Toggle("Use Calendar", isOn: Binding(get: { sync.calendarOn }, set: { sync.setCalendar($0) }))
                    if sync.calendarOn {
                        Picker("Calendar", selection: Binding(get: { sync.calendarID ?? "" }, set: { sync.calendarID = $0; sync.sync() })) {
                            ForEach(sync.calendars, id: \.calendarIdentifier) { Text("\($0.title) (\(CalendarSync.account($0).name))").tag($0.calendarIdentifier) }
                        }
                        .controlSize(.small)
                        Text(sync.account(calendarID: sync.calendarID).note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                if !sync.status.isEmpty { Text(sync.status).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if CalendarSync.remindersGranted || CalendarSync.eventsGranted {
                    Button("Remove Everything Passage Added\u{2026}", role: .destructive) { sync.confirmRemoveEverything() }.controlSize(.small)
                }
            }
        }
        .onAppear { sync.refreshCalendars() }
    }

    func source(_ title: String, _ subtitle: String, _ value: String?, _ icon: String, removeTitle: String = "Remove",
                organize: OrganizeKind? = nil,
                choose: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        OptionCard(icon: icon, title: title, subtitle: subtitle, done: value != nil, minHeight: 128) {
            Text(value.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not set")
                .font(.caption).foregroundStyle(value == nil ? .secondary : .primary)
                .lineLimit(1).truncationMode(.middle).help(value ?? "")
            HStack(spacing: 6) {
                Button(value == nil ? "Choose…" : "Change…", action: choose)
                if value != nil { Button(removeTitle, role: .destructive, action: remove) }
            }
            .controlSize(.small).padding(.top, 2)
            if let kind = organize, value != nil {
                HStack(spacing: 6) {
                    Button { organizer.start(kind, lib: lib) } label: { Label("Organize with AI\u{2026}", systemImage: "sparkles") }
                        .disabled(ai.provider == .off || organizer.open || lib.indexing)
                        .help(ai.provider == .off ? "Turn on the AI helper in Settings first"
                                                  : "The AI helper proposes topic folders for these files. You see the proposal before anything moves.")
                    if organizer.hasLog(kind) {
                        Button("Undo Last Move") { organizer.undo(kind, lib: lib) }
                            .help("Put the files back where they were before the last Organize with AI")
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Citations

struct CitationSettings: View {
    @ObservedObject var lib: Library
    @ObservedObject var bib = BibExport.shared

    var body: some View {
        SwiftUI.Section("Citation style") {
            Text("Used when you copy a quote, in drafts and in the reference list.").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 10) {
                style("apa", "APA 7", "Psychology and most social sciences.", "(Smith & Lee, 2021, p. 5)", "text.quote")
                style("pandoc", "Pandoc", "Markdown drafts with Zotero or Pandoc.", "[@smith2021, p. 5]", "chevron.left.forwardslash.chevron.right")
                style("latex", "LaTeX", "LaTeX and Overleaf.", "\\cite[p.~5]{smith2021}", "function")
            }
        }
        SwiftUI.Section("BibTeX for LaTeX, Pandoc and Quarto") {
            Text("Every reference Passage knows, with the details from Zotero, your .bib files and Find Online. A draft goes to Overleaf from the Export menu of the draft, as a zip with main.tex and references.bib.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "square.and.arrow.up", title: "Export once", subtitle: "Your library as one .bib file.", minHeight: 110) {
                    Button("Export Library as BibTeX\u{2026}") { bib.exportOnce(lib: lib) }.controlSize(.small).padding(.top, 2)
                }
                OptionCard(icon: "arrow.triangle.2.circlepath", title: "Keep a .bib file up to date",
                           subtitle: "Rewritten whenever your references change, for a LaTeX project on this Mac.",
                           done: bib.livePath != nil, minHeight: 110) {
                    Text(bib.livePath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not set")
                        .font(.caption).foregroundStyle(bib.livePath == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        Button(bib.livePath == nil ? "Choose\u{2026}" : "Change\u{2026}") { bib.chooseLive(lib: lib) }
                        if bib.livePath != nil { Button("Stop", role: .destructive) { bib.stopLive() }.help("Passage stops writing the file. The file stays.") }
                    }
                    .controlSize(.small).padding(.top, 2)
                    if !bib.status.isEmpty { Text(bib.status).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        #if !APPSTORE
        SwiftUI.Section("After copying") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "doc.on.clipboard", title: "Copy only",
                           subtitle: "You press Command-V where you want the quote.",
                           selected: !lib.autoPaste, minHeight: 84) { lib.autoPaste = false }
                OptionCard(icon: "text.insert", title: "Copy and paste",
                           subtitle: "Passage pastes into the app you were writing in.",
                           selected: lib.autoPaste, minHeight: 84) {
                    lib.autoPaste = true
                    lib.requestAccessibilityIfNeeded()
                }
            }
            Text("Pasting for you needs Accessibility access in System Settings. Without it, press Command-V yourself.")
                .font(.caption).foregroundStyle(.secondary)
        }
        #endif
    }

    func style(_ tag: String, _ title: String, _ subtitle: String, _ sample: String, _ icon: String) -> some View {
        OptionCard(icon: icon, title: title, subtitle: subtitle, selected: lib.format == tag, minHeight: 124,
                   action: { lib.format = tag }) {
            Text(sample).font(.system(.caption, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.1)))
                .padding(.top, 2)
        }
    }
}

// MARK: - Quick search

struct QuickSearchSettings: View {
    @ObservedObject var key = QuickSearchKey.shared
    @ObservedObject var spotlight = SpotlightIndex.shared
    @ObservedObject var voice = VoiceSearch.shared

    var body: some View {
        SwiftUI.Section("Shortcut") {
            HStack(spacing: 10) {
                Picker("Open Quick Search with", selection: $key.spec) {
                    ForEach(HotKeySpec.presets, id: \.self) { p in Text(p.name).tag(p) }
                }
                .frame(maxWidth: 360)
                Spacer()
                Button("Open Quick Search") { AppController.shared?.showPanel() }
            }
            .padding(.vertical, 4)
            if let who = key.conflict(for: key.spec) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(who) already uses \(key.spec.name), so macOS opens it instead of Passage.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.callout)
                    Text(key.spec == .commandSpace
                         ? "To use Command-Space for Passage, turn off the Spotlight shortcut first: System Settings > Keyboard > Keyboard Shortcuts > Spotlight. Passage never changes macOS shortcuts itself."
                         : "Turn that shortcut off in System Settings > Keyboard > Keyboard Shortcuts, or pick another combination.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open Keyboard Shortcuts") { key.openShortcutSettings() }.controlSize(.small)
                }
            } else if key.registerFailed {
                Label("Another app already uses \(key.spec.name). Pick another combination.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            } else if key.spec == .commandSpace {
                Label("Command-Space is free: the Spotlight shortcut is off.", systemImage: "checkmark.circle").foregroundStyle(.green).font(.callout)
            }
            Text("Works from any app, also when the Passage window is closed.").font(.caption).foregroundStyle(.secondary)
        }
        SwiftUI.Section("Passages in Spotlight") {
            Toggle("Show my papers and highlights in macOS Spotlight", isOn: $spotlight.enabled)
            Text(spotlight.enabled
                 ? "\(spotlight.count.formatted()) items. Spotlight matches the words you type; Quick Search matches the meaning. Choosing a result opens the paper at its page. Nothing leaves your Mac."
                 : "Off. When on, titles, authors and your highlights appear in Spotlight (Command-Space), and a click opens the page in Passage. Folders you exclude are never added.")
                .font(.caption).foregroundStyle(.secondary)
        }
        SwiftUI.Section("Voice search") {
            Toggle("Let me search by speaking", isOn: $voice.enabled)
            Text(voice.enabled
                 ? "A microphone button appears in Search. It listens only while it is on, and recognition runs on this Mac: if your language has no on-device model, Passage will not listen. \(voice.permissionSummary)"
                 : "Off. When on, macOS asks for the microphone and for speech recognition the first time you press the button. Nothing is recorded or kept.")
                .font(.caption).foregroundStyle(.secondary)
            if voice.enabled && !voice.onDeviceAvailable {
                Label("No on-device speech model for \(Locale.current.identifier). Add it under System Settings > Keyboard > Dictation.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
        }
        SwiftUI.Section("How it works") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "1.circle", title: "Press the shortcut", subtitle: "A small search panel opens over the app you are writing in.", minHeight: 96)
                OptionCard(icon: "2.circle", title: "Type what you remember", subtitle: "A few words are enough. Use the arrow keys to pick a passage.", minHeight: 96)
                OptionCard(icon: "3.circle", title: "Press Return", subtitle: "The quote is copied with its page and citation.", minHeight: 96)
            }
        }
    }
}

// MARK: - Index

struct IndexSettings: View {
    @ObservedObject var lib: Library
    private struct SelectedPDF: Identifiable { let id=UUID(); let url:URL }
    @State private var chapterFile:SelectedPDF?
    @State private var review:SelectedPDF?
    @AppStorage("useOCRia") private var useOCRia = false
    @AppStorage("readTables") private var readTables = false

    var body: some View {
        SwiftUI.Section("What Passage has read") {
            HStack(alignment: .top, spacing: 10) {
                stat("doc.on.doc", "Documents", lib.docs.count.formatted())
                stat("text.alignleft", "Passages", lib.passageCount.formatted())
                stat("highlighter", "Highlights", lib.annotations.count.formatted())
            }
            if lib.indexing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(lib.progressTotal > 0 ? "Reading \(lib.progressDone) of \(lib.progressTotal)" : "Checking library…").font(.callout)
                }
            }
            if let p = lib.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            LabeledContent("Stored at") {
                HStack(spacing: 8) {
                    Text((lib.indexPath as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: lib.indexPath)])
                    }
                    .controlSize(.small)
                }
            }
        }
        SwiftUI.Section("Scanned pages") {
            Toggle("Try OCRia locally on scanned PDF pages", isOn: $useOCRia)
                .disabled(lib.indexing || (!OCRia.available && !useOCRia))
                .onChange(of: useOCRia) { _, on in Extract.useOCRia = on }
            Text(OCRia.available ? "Reading stays on this Mac. Text pages keep their PDF text. Enable tables below to index detected grids. Use Update to apply settings to existing documents." : "OCRia is unavailable. Apple Vision will read scans.")
                .font(.caption).foregroundStyle(.secondary)
        }
        #if !APPSTORE
        SwiftUI.Section("Review a PDF") {
            Button("Open chapter map…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.pdf]
                if panel.runModal() == .OK, let url = panel.url { chapterFile = SelectedPDF(url:url) }
            }.sheet(item:$chapterFile) { file in ChapterMap(url:file.url) }
            Button("Compare readers and correct a page…") {
                let p=NSOpenPanel()
                p.allowedContentTypes=[.pdf]
                if p.runModal() == .OK,let u=p.url {review=SelectedPDF(url:u)}
            }.sheet(item:$review) { document in
                ScanReview(url:document.url,lib:lib)
            }
            Text("Choose the original file in your library. Corrections stay on this Mac, linked to the file path and page image.").font(.caption).foregroundStyle(.secondary)
        }
        #endif
        SwiftUI.Section("Tables") {
            Toggle("Read tables from the page images", isOn: $readTables)
                .onChange(of: readTables) { _, on in Extract.readTables = on }
            Text(readTables
                 ? "On for papers read from now on. Tables are detected locally with the selected reader and each table is added as a passage you can search and quote. Use Update Now below to apply this setting to existing papers. Reading is slower, and a table can be read wrongly: check it against the PDF before you quote it."
                 : "Off. When on, tables in your PDFs become searchable passages (for example \"which model had the highest score\"). Everything is read on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
        SwiftUI.Section("Keep it current") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "arrow.clockwise", title: "Update now",
                           subtitle: "Reads files that are new or changed since the last time.", minHeight: 116) {
                    Button("Update Now") { lib.startIndexing() }.disabled(lib.indexing).controlSize(.small).padding(.top, 2)
                }
                OptionCard(icon: "arrow.triangle.2.circlepath", title: "Rebuild the index",
                           subtitle: "Reads every document again. Your files are not changed.", minHeight: 116) {
                    Button("Rebuild Index") { lib.rebuildIndex() }.disabled(lib.indexing).controlSize(.small).padding(.top, 2)
                }
            }
        }
    }

    func stat(_ icon: String, _ title: String, _ value: String) -> some View {
        OptionCard(icon: icon, title: title, minHeight: 84) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
    }
}

// MARK: - Updates

#if !APPSTORE
struct UpdatesPane: View {
    @ObservedObject var updater = Updater.shared

    var stageText: String? {
        switch updater.stage {
        case .idle: return nil
        case .downloading: return "Downloading the update…"
        case .verifying: return "Checking the checksum and signature…"
        case .installing: return "Installing. Passage will restart in a moment."
        case .failed(let reason): return reason
        }
    }
    var failed: Bool { if case .failed = updater.stage { return true } else { return false } }

    var body: some View {
        SwiftUI.Section("This Mac") {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: updater.available == nil ? "checkmark.seal.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(updater.available == nil ? Appearance.shared.success : Appearance.shared.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(updater.available.map { "Passage \($0) is available" } ?? "Passage \(appVersion)").font(.headline)
                    Text(updater.status ?? updater.lastCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))" }
                         ?? "Updates are published as GitHub releases.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if updater.checking { ProgressView().controlSize(.small) }
                Button("Check Now") { updater.check(manual: true) }.disabled(updater.checking || updater.busy)
            }
            .padding(.vertical, 4)
        }
        if let r = updater.release, updater.available != nil {
            SwiftUI.Section("What is new in \(r.version)") {
                ScrollView { ReleaseNotes(text: r.notes) }.frame(maxHeight: 180)
                if let stageText {
                    HStack(spacing: 6) {
                        if updater.busy { ProgressView().controlSize(.small) } else { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        Text(stageText).font(.caption)
                    }
                } else {
                    Text("Passage downloads the update, checks its checksum and signature, then restarts. Your library, drafts and settings are kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Release Page") { updater.openReleasePage() }
                    Spacer()
                    Button(failed ? "Try Again" : "Install and Relaunch") { updater.installAndRelaunch() }
                        .buttonStyle(.borderedProminent).disabled(updater.busy)
                }
            }
        }
        SwiftUI.Section("Checking") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "calendar", title: "Once a day", subtitle: "Passage looks for a new version and tells you. Nothing installs without your click.",
                           selected: updater.autoCheck, minHeight: 96) { updater.autoCheck = true }
                OptionCard(icon: "hand.tap", title: "Only when I ask", subtitle: "No checks until you press Check Now.",
                           selected: !updater.autoCheck, minHeight: 96) { updater.autoCheck = false }
            }
        }
    }
}
#endif

// MARK: - About

struct AboutSettings: View {
    @ObservedObject var model: MainModel
    var body: some View {
        SwiftUI.Section {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Passage: Find and Cite").font(.title3.weight(.semibold))
                    Text("Version \(appVersion)").foregroundStyle(.secondary)
                    Text("Made by Framewright").foregroundStyle(.secondary)
                }
                Spacer()
                #if !APPSTORE
                Button("Release Page") { Updater.shared.openReleasePage() }
                #endif
            }
            .padding(.vertical, 6)
        }
        SwiftUI.Section("Privacy") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "internaldrive", title: "Your library stays here",
                           subtitle: "The index, drafts, notes and settings are kept on this Mac.", minHeight: 104)
                OptionCard(icon: "sparkles", title: "AI only when you turn it on",
                           subtitle: "Then only your question and the passages found for it are sent.", minHeight: 104)
                #if !APPSTORE
                OptionCard(icon: "arrow.down.circle", title: "Update checks",
                           subtitle: "Only read the list of Passage releases on GitHub, when you allow it or ask.", minHeight: 104)
                #endif
            }
            Button("Open Privacy Settings…") { model.settingsCategory = .privacy }
        }
    }
}
