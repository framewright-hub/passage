import SwiftUI
import UniformTypeIdentifiers

/// Settings on the iPad: the categories in the middle column, the chosen page in the detail column,
/// with the same choices as the Mac's Settings where the iPad can offer them.
enum SettingsPageID: String, CaseIterable, Identifiable {
    case appearance, citations, library, reminders, ai, privacy, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .appearance: return "Appearance"
        case .citations: return "Citations"
        case .library: return "Library"
        case .reminders: return "Reminders and Calendar"
        case .ai: return "AI Helper"
        case .privacy: return "Privacy"
        case .about: return "About"
        }
    }
    var subtitle: String {
        switch self {
        case .appearance: return "Light or dark, styles, text size, reading surface"
        case .citations: return "APA 7, Pandoc or LaTeX"
        case .library: return "Folders, index, update"
        case .reminders: return "Due dates and deadlines next to your other plans"
        case .ai: return "Apple Intelligence or your own API key"
        case .privacy: return "What stays on this iPad"
        case .about: return "Version and licence"
        }
    }
    var symbol: String {
        switch self {
        case .appearance: return "paintpalette"
        case .citations: return "text.quote"
        case .library: return "books.vertical"
        case .reminders: return "checklist"
        case .ai: return "sparkles"
        case .privacy: return "lock"
        case .about: return "info.circle"
        }
    }
}

struct SettingsCategories: View {
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        List(SettingsPageID.allCases) { p in
            let on = model.settingsPage == p
            Button { model.settingsPage = p; model.compactColumn = .detail } label: {
                HStack(spacing: 12) {
                    Image(systemName: p.symbol).font(.title3).foregroundStyle(look.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.headline)
                        Text(p.subtitle).font(.subheadline).muted()
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .deskRow(on, look, scheme)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        // inset like Drafts and the Reading List: a plain list ran the rows to the window's edges in a narrow window
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Settings")
    }
}

struct SettingsPage: View {
    let page: SettingsPageID
    @EnvironmentObject var library: MobileLibrary
    var body: some View {
        switch page {
        case .appearance: AppearancePage()
        case .citations: CitationsPage()
        case .library: LibraryPage(progress: library.progress)
        case .reminders: RemindersPage()
        case .ai: AIHelperPage()
        case .privacy: PrivacyPage()
        case .about: AboutPage()
        }
    }
}

/// A settings page: groups on a scrolling page. Not a Form: on iPadOS a Form row that holds several buttons in a
/// grid does not pass a tap to the button under the finger.
struct SettingsScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content() }
                .padding(20)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(look.content(scheme))
    }
}

/// A titled group of settings on a card.
struct SettingsGroup<Content: View>: View {
    let content: Content
    let header: Text
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    init(@ViewBuilder content: () -> Content, header: () -> Text) {
        self.content = content()
        self.header = header()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header.font(Theme.serif(19)).foregroundStyle(look.text(scheme)).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.card(scheme)))
        }
    }
}

/// A choice shown as a card, as in the Mac's settings.
struct ChoiceCard<Accessory: View>: View {
    let icon: String
    let title: String
    var subtitle = ""
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var accessory: () -> Accessory
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.title3).foregroundStyle(selected ? look.accent : .secondary)
                Text(title).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).muted().multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                accessory()
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? look.selection(scheme) : look.card2(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? look.accentText(scheme) : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension ChoiceCard where Accessory == EmptyView {
    init(icon: String, title: String, subtitle: String = "", selected: Bool, action: @escaping () -> Void) {
        self.init(icon: icon, title: title, subtitle: subtitle, selected: selected, action: action) { EmptyView() }
    }
}

private let cardColumns = [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)]

struct AppearancePage: View {
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    ChoiceCard(icon: "circle.lefthalf.filled", title: "System", subtitle: "Follows your iPad. Default.",
                               selected: look.style == nil && look.mode == "system") { look.mode = "system" }
                    ChoiceCard(icon: "sun.max", title: "Light", subtitle: "Always light.",
                               selected: look.style == nil && look.mode == "light") { look.mode = "light" }
                    ChoiceCard(icon: "moon", title: "Dark", subtitle: "Always dark.",
                               selected: look.style == nil && look.mode == "dark") { look.mode = "dark" }
                }
                .disabled(look.style != nil).opacity(look.style != nil ? 0.5 : 1)
                if let s = look.style {
                    Text("The \(s.name) style sets light or dark itself.").font(.caption).muted()
                }
            } header: { Text("Light or dark") }

            SettingsGroup {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10, alignment: .top)], spacing: 10) {
                    styleCard(nil)
                    ForEach(StyleSpec.premium) { styleCard($0) }
                }
                Text("Styles change the window around your work. Passages, notes and PDFs keep a plain reading surface for long reading.")
                    .font(.caption).muted()
            } header: { Text("Style") }

            SettingsGroup {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Text size"); Spacer(); Text("\(Int(look.textSize)) pt").muted().monospacedDigit() }
                    HStack {
                        Text("Small").font(.caption).muted()
                        Slider(value: $look.textSize, in: 12...22, step: 1).accessibilityLabel("Text size")
                        Text("Large").font(.caption).muted()
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reading surface")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                        ForEach(["automatic", "paper", "sepia", "snow", "night"], id: \.self) { surfaceCard($0) }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Line spacing")
                    LazyVGrid(columns: cardColumns, spacing: 10) {
                        spacing("compact", "Compact", "More lines on screen.", 2)
                        spacing("comfortable", "Comfortable", "Default.", 4)
                        spacing("airy", "Airy", "Easier on tired eyes.", 6)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Font for reading")
                    LazyVGrid(columns: cardColumns, spacing: 10) {
                        font("system", "System", .system(size: 22), note: "")
                        font("newyork", "New York", .system(size: 22, design: .serif), note: "Default")
                        font("georgia", "Georgia", .custom("Georgia", size: 22), note: "")
                    }
                }
            } header: { Text("Reading") }

            SettingsGroup {
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    ChoiceCard(icon: "list.bullet", title: "Regular", subtitle: "More room around each result.", selected: !look.compact) { look.compact = false }
                    ChoiceCard(icon: "list.dash", title: "Compact", subtitle: "More results on screen at once.", selected: look.compact) { look.compact = true }
                }
            } header: { Text("Lists") }

            SettingsGroup {
                preview
            } header: { Text("Live preview") }
        }
        .navigationTitle("Appearance")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Initial confidence under fair conditions").font(look.ui(14, .semibold))
                Text("High-confidence initial identifications were correct in 91 percent of cases.").font(look.ui(15)).lineLimit(3)
                Text("(Ortega et al., 2023, p. 1)").font(look.ui(12)).muted()
            }
            .padding(.vertical, look.rowPadding + 6).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.content(scheme))
            Text("\u{201C}Initial confidence was informative when the lineup was administered double-blind and before any feedback.\u{201D}")
                .font(look.reading(17)).lineSpacing(look.leading).foregroundStyle(look.readingText(scheme))
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(look.readingBG(scheme))
                .overlay(alignment: .leading) { Rectangle().fill(look.accent).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.25)))
        .environment(\.colorScheme, look.colorScheme ?? scheme)
    }

    private func styleCard(_ s: StyleSpec?) -> some View {
        let selected = (s?.id ?? "native") == look.styleID
        let dark = s?.dark ?? (scheme == .dark)
        return Button { look.styleID = s?.id ?? "native" } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    HStack(spacing: 0) {
                        (s.map { Color(hex: $0.sidebar) } ?? Theme.sidebar(scheme)).frame(width: 32)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(0..<3) { i in
                                RoundedRectangle(cornerRadius: 1.5).fill((dark ? Color.white : Color.black).opacity(i == 0 ? 0.45 : 0.18))
                                    .frame(width: i == 0 ? 44 : 58, height: 3)
                            }
                        }
                        .padding(7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        // the default is the Study Desk look: its canvas and its indigo, not plain system grey
                        .background(s.map { Color(hex: $0.content) } ?? Desk.canvas.of(scheme))
                    }
                    Circle().fill(s.map { Color(hex: $0.accent) } ?? Desk.accentText.of(scheme)).frame(width: 9, height: 9).padding(6)
                }
                .frame(height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 4) {
                    Text(s?.name ?? "Passage").font(.caption).lineLimit(1)
                    if s == nil { Text("Default").font(.caption).muted() }
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.card2(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? look.accentText(scheme) : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s?.name ?? "Passage, default style")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func surfaceCard(_ id: String) -> some View {
        let c = StyleSpec.surfaces.first { $0.id == id }
        let selected = look.surface == id
        return Button { look.surface = id } label: {
            VStack(spacing: 6) {
                Text("Aa").font(.system(size: 20, design: .serif))
                    .foregroundStyle(c.map { Color(hex: $0.text) } ?? .primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 8).fill(c.map { Color(hex: $0.bg) } ?? Color.secondary.opacity(0.1)))
                Text(id == "automatic" ? "Automatic" : id.capitalized).font(.caption)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.card2(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? look.accentText(scheme) : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func spacing(_ tag: String, _ title: String, _ subtitle: String, _ gap: CGFloat) -> some View {
        ChoiceCard(icon: "text.alignleft", title: title, subtitle: subtitle, selected: look.lineSpacing == tag, action: { look.lineSpacing = tag }) {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.45)).frame(width: i == 2 ? 40 : 64, height: 3)
                }
            }
            .padding(.top, 4)
        }
    }

    private func font(_ tag: String, _ title: String, _ f: Font, note: String) -> some View {
        ChoiceCard(icon: "book", title: title, subtitle: note, selected: look.readingFont == tag, action: { look.readingFont = tag }) {
            Text("Aa").font(f).padding(.top, 2)
        }
    }
}

struct CitationsPage: View {
    @EnvironmentObject var look: MobileAppearance

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                Text("Used when you copy a quote or a citation, and shown next to every result.").font(.caption).muted()
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    style("apa", "APA 7", "Psychology and most social sciences.", "(Smith & Lee, 2021, p. 5)", "text.quote")
                    style("pandoc", "Pandoc", "Markdown drafts with Zotero or Pandoc.", "[@smith2021, p. 5]", "chevron.left.forwardslash.chevron.right")
                    style("latex", "LaTeX", "LaTeX and Overleaf.", "\\cite[p.~5]{smith2021}", "function")
                }
            } header: { Text("Citation style") }
        }
        .navigationTitle("Citations")
    }

    private func style(_ tag: String, _ title: String, _ subtitle: String, _ example: String, _ icon: String) -> some View {
        ChoiceCard(icon: icon, title: title, subtitle: subtitle, selected: look.citationFormat == tag, action: { look.citationFormat = tag }) {
            Text(example).font(.system(.caption, design: .monospaced)).padding(.top, 2)
        }
    }
}

struct LibraryPage: View {
    @EnvironmentObject var library: MobileLibrary
    @ObservedObject var progress: IndexProgress
    @StateObject private var picking = Box<MobileLibrary.Source?>(nil)
    @StateObject private var confirmRebuild = Box(false)
    @StateObject private var pickingVault = Box(false)
    @StateObject private var noteStatus = Box("")
    @StateObject private var confirmRemoveFound = Box(false)
    @EnvironmentObject var lookup: MobileLookup
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                ForEach(MobileLibrary.Source.allCases, id: \.self) { s in sourceRow(s) }
                if library.usingSample {
                    Text("You are looking at the sample library. Every paper, author and number in it is made up.").font(.footnote)
                }
            } header: { Text("Where your reading is") }

            SettingsGroup {
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    stat("doc.on.doc", "Documents", "\(library.counts.docs)")
                    stat("text.alignleft", "Passages", "\(library.counts.chunks)")
                    stat("highlighter", "Highlights", "\(library.docs.reduce(0) { $0 + $1.annotations })")
                }
                if let p = library.indexing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(p.total > 0 ? "Reading \(p.done) of \(p.total)" : "Checking library…")
                    }
                }
                if let p = library.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if !library.status.isEmpty { Text(library.status).font(.footnote).muted() }
            } header: { Text("What Passage has read") }

            SettingsGroup {
                Text("One Markdown note per paper in your Obsidian vault or any folder: the APA reference, a link back to the paper in Passage and every highlight with its page. Your own text below Passage's part is never changed, and a note Passage did not write is left alone. The same notes as Passage on the Mac.")
                    .font(.caption).muted()
                HStack {
                    VStack(alignment: .leading) {
                        Text("Folder for notes")
                        Text(library.vault?.lastPathComponent ?? "Not chosen").font(.caption).muted()
                    }
                    Spacer()
                    Button(library.vault == nil ? "Choose" : "Change") { pickingVault.value = true }.buttonStyle(.borderless)
                    if library.vault != nil { Button("Remove", role: .destructive) { library.forgetVault() }.buttonStyle(.borderless) }
                }
                if library.vault != nil {
                    Button("Update All Notes") { Task { noteStatus.value = await library.updateLiteratureNotes() } }
                    if !noteStatus.value.isEmpty { Text(noteStatus.value).font(.footnote).muted() }
                }
                Text("To write a note, open a paper in Papers and press Literature Note.").font(.footnote).muted()
            } header: { Text("Literature notes for Obsidian") }

            SettingsGroup {
                Text("When a paper's reference is incomplete, Find Online under the paper looks up the missing details at Crossref, the free registry behind DOIs. You see what was found before anything is kept, only empty fields are filled, and your .bib files are never changed. The same as Passage on the Mac.")
                    .font(.caption).muted()
                Toggle("Look up without asking each time", isOn: $lookup.allowed)
                HStack {
                    Text(lookup.count == 1 ? "Details kept for 1 paper" : "Details kept for \(lookup.count) papers")
                    Spacer()
                    if lookup.count > 0 {
                        Button("Remove", role: .destructive) { confirmRemoveFound.value = true }.buttonStyle(.borderless)
                    }
                }
            } header: { Text("Find Online") }

            SettingsGroup {
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    ChoiceCard(icon: "arrow.clockwise", title: "Update now", subtitle: "Reads files that are new or changed since the last time.",
                               selected: false) { library.update() }
                    ChoiceCard(icon: "arrow.triangle.2.circlepath", title: "Rebuild the index", subtitle: "Reads every document again. Your files are not changed.",
                               selected: false) { confirmRebuild.value = true }
                }
                .disabled(library.indexing != nil)
            } header: { Text("Keep it current") }
        }
        .navigationTitle("Library")
        .modifier(SourcePicker(picking: picking, library: library))
        .fileImporter(isPresented: $pickingVault.value, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { library.chooseVault(url) }
        }
        .alert("Rebuild the index?", isPresented: $confirmRebuild.value) {
            Button("Rebuild Index") { library.rebuild() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Passage reads every paper and note again. Your files and Copied stay as they are.")
        }
        .alert("Remove the details found online?", isPresented: $confirmRemoveFound.value) {
            Button("Remove Details", role: .destructive) { lookup.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("References go back to what your .bib files and PDFs say. You can look them up again.")
        }
    }

    private func sourceRow(_ s: MobileLibrary.Source) -> some View {
        let chosen: URL? = library.folders[s]
        return HStack {
            VStack(alignment: .leading) {
                Text(s.label)
                Text(chosen?.lastPathComponent ?? "Not chosen").font(.caption).muted()
            }
            Spacer()
            Button(chosen == nil ? "Choose" : "Change") { picking.value = s }.buttonStyle(.borderless)
            if chosen != nil && s != .pdfs {
                Button("Remove", role: .destructive) { library.forget(s) }.buttonStyle(.borderless)
            }
        }
    }

    private func stat(_ icon: String, _ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).muted()
            Text(title).font(.callout.weight(.semibold))
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.card2(scheme)))
        .accessibilityElement(children: .combine)
    }
}

struct PrivacyPage: View {
    var body: some View {
        SettingsScroll {
            SettingsGroup {
                LazyVGrid(columns: cardColumns, spacing: 10) {
                    ChoiceCard(icon: "internaldrive", title: "Your library stays here",
                               subtitle: "The index, Copied and settings are kept on this iPad. Your papers are read where they are.", selected: false) {}
                    ChoiceCard(icon: "person.crop.circle.badge.xmark", title: "No account",
                               subtitle: "Passage has no account, no analytics and no tracking.", selected: false) {}
                    ChoiceCard(icon: "wifi.slash", title: "Nothing sent",
                               subtitle: "Passage makes no network requests of its own unless you ask for them. With the AI helper and an API key, your question and the matching passages go to the provider you chose, after you allow it. Find Online sends one paper's DOI, or its title, first author and year, to Crossref, after you allow it. With Reminders or Calendar on, iPadOS syncs what Passage adds there.", selected: false) {}
                }
                .allowsHitTesting(false)
            } header: { Text("Privacy") }
        }
        .navigationTitle("Privacy")
    }
}

struct AboutPage: View {
    var body: some View {
        SettingsScroll {
            SettingsGroup {
                LabeledContent("Version", value: appVersion)
                LabeledContent("Search model", value: "BAAI/bge-small-en-v1.5 (MIT)")
                LabeledContent("Licence", value: "Apache License 2.0")
                Link("Source code on GitHub", destination: URL(string: "https://github.com/framewright-hub/passage")!)
            } header: { Text("Passage: Find and Cite") }
            SettingsGroup {
                Text("The iPad version is an early version. On the Mac Passage also has Zotero, old Word (.doc) notes, Word export, the visual draft editor, organizing folders with AI and AI through a ChatGPT or Claude plan; some come to the iPad step by step.")
                    .font(.footnote)
            } header: { Text("This version") }
        }
        .navigationTitle("About")
    }
}

/// Reminders and Calendar: the same choices as on the Mac (Settings, Reminders and Calendar).
struct RemindersPage: View {
    @EnvironmentObject var tasks: MobileTasks
    @Environment(\.openURL) private var openURL
    @StateObject private var confirmRemove = Box(false)

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                Text("Your reading plan and deadlines next to your other plans, on this iPad and on your iPhone. Passage changes only the reminders and events it made.")
                    .font(.caption).muted()
                Toggle(isOn: Binding(get: { tasks.remindersOn }, set: { tasks.setReminders($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use Reminders")
                        Text("Reading due dates and draft deadlines as reminders at 9:00, with a link back to Passage. Ticking off a reading reminder marks the paper as read.")
                            .font(.caption).muted()
                    }
                }
                if tasks.remindersOn {
                    Picker("List", selection: Binding(get: { tasks.listID ?? "" }, set: { tasks.listID = $0 })) {
                        ForEach(tasks.lists, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                    }
                }
            } header: { Text("Reminders") }

            SettingsGroup {
                Toggle(isOn: Binding(get: { tasks.calendarOn }, set: { tasks.setCalendar($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use Calendar")
                        Text("Draft deadlines as all-day events in the calendar you choose, next to meetings with your supervisor.")
                            .font(.caption).muted()
                    }
                }
                if tasks.calendarOn {
                    Picker("Calendar", selection: Binding(get: { tasks.calendarID ?? "" }, set: { tasks.calendarID = $0 })) {
                        ForEach(tasks.calendars, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                    }
                }
            } header: { Text("Calendar") }

            SettingsGroup {
                if !tasks.status.isEmpty { Text(tasks.status).font(.footnote).muted() }
                Text("Using Passage on a Mac with the same Apple account? Passage takes over the reminders and events it made there instead of making them twice. The due dates come from the device that synced last, so plan your reading on one of them.")
                    .font(.footnote).muted()
                if AppleTasks.remindersGranted || AppleTasks.eventsGranted {
                    Button("Remove Everything Passage Added", role: .destructive) { confirmRemove.value = true }
                }
            } header: { Text("Status") }
        }
        .navigationTitle("Reminders and Calendar")
        .onAppear { tasks.refresh() }
        .alert("Remove everything Passage added to Reminders and Calendar?", isPresented: $confirmRemove.value) {
            Button("Remove", role: .destructive) { tasks.removeEverything() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Passage switches both off and deletes the reminders and events it made, ticked-off reminders included, and the Passage list if nothing else is in it. Your own reminders and events stay.")
        }
        .alert("Passage has no access to \(tasks.denied ?? "")", isPresented: Binding(get: { tasks.denied != nil }, set: { if !$0 { tasks.denied = nil } })) {
            Button("Open Settings") { if let u = Self.settingsURL { openURL(u) }; tasks.denied = nil }
            Button("Cancel", role: .cancel) { tasks.denied = nil }
        } message: {
            Text("Allow it in the Settings app under Passage, then switch this on again.")
        }
    }

    #if os(iOS)
    static let settingsURL = URL(string: UIApplication.openSettingsURLString)
    #else
    static let settingsURL: URL? = nil
    #endif
}
