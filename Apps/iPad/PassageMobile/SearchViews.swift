import SwiftUI
import UniformTypeIdentifiers

/// The middle column: search field, filters and results. In a compact window it is the whole app.
struct ResultsColumn: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            switch model.section {
            case .search, .highlights: searchList
            case .all, .papers, .notes: DocumentList(filter: model.section)
            case .dashboard: DashboardColumn()
            case .reading: ReadingList()
            case .matrix: MatrixList()
            case .copied: CopiedList()
            case .drafts: DraftList()
            case .ask: AskList()
            case .settings: SettingsCategories()
            }
        }
        .background(look.content(scheme))
    }

    private var searchList: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.accentText(scheme)).accessibilityHidden(true)
                TextField("Describe the passage in your own words", text: $model.query)
                    .foregroundStyle(look.text(scheme))
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.run(on: library) } }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(look.muted(scheme)) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.card(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(focused ? look.accentText(scheme) : look.line(scheme), lineWidth: focused ? 2 : 1))

            HStack(spacing: 6) {
                ForEach([("all", "All"), ("papers", "Papers"), ("highlights", "Highlights"), ("notes", "Notes")], id: \.0) { key, label in
                    let on = model.filter == key
                    Button(label) { model.filter = key }
                        .font(look.ui(14, on ? .semibold : .regular))
                        .foregroundStyle(on ? look.card(scheme) : look.text(scheme))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Capsule().fill(on ? look.text(scheme) : look.card(scheme)))
                        .contentShape(Capsule())
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if model.searched {
                    Text("\(model.results.count)").font(look.ui(13)).monospacedDigit().foregroundStyle(look.muted(scheme))
                        .accessibilityLabel("\(model.results.count) results")
                }
            }

            if model.results.isEmpty {
                emptyState.frame(maxHeight: .infinity, alignment: .top)
            } else {
                List(model.results, id: \.chunkID) { h in
                    let on = model.selected == h.chunkID
                    Button { model.choose(h) } label: { ResultRow(hit: h, selected: on).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        // the chosen result is the one dark card of the column, the others are paper
                        .listRowBackground(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(on ? look.darkCard(scheme) : look.card(scheme)).padding(.vertical, 4))
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .contextMenu { CopyMenu(hit: h) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
        .navigationTitle(model.section == .highlights ? "Highlights" : "Search")
        .inlineTitle()
        // No focus on launch: on an iPad without a keyboard the on-screen keyboard would cover half the window.
        // Command-F focuses the field, as on the Mac.
        .background { Button("Find") { focused = true }.keyboardShortcut("f", modifiers: .command).hidden() }
        .task(id: model.query + "|" + model.filter + "|" + look.citationFormat) {
            try? await Task.sleep(nanoseconds: 300_000_000)   // search when typing pauses
            await model.run(on: library)
        }
    }

    @ViewBuilder private var emptyState: some View {
        if model.searched {
            Text("Nothing found for this. Try other words, or check that the paper is in your folder.")
                .foregroundStyle(look.muted(scheme)).padding(.top, 24)
        } else if library.usingSample {
            Button("Try: are confident witnesses usually right") {
                model.query = "are confident witnesses usually right"
                Task { await model.run(on: library) }
            }
                .foregroundStyle(look.accentText(scheme))
                .padding(.top, 24)
        }
    }
}

struct ResultRow: View {
    let hit: Hit
    var selected = false
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = selected ? Desk.onDark : look.text(scheme), soft = selected ? Desk.onDark2 : look.muted(scheme)
        VStack(alignment: .leading, spacing: look.compact ? 3 : 6) {
            Text(hit.title).font(look.ui(13, .semibold)).foregroundStyle(soft).lineLimit(1)
            Text(hit.text).font(look.reading(16)).foregroundStyle(ink).lineLimit(look.compact ? 3 : 4)
            HStack(spacing: 6) {
                Text(MobileLibrary.citation(hit)).font(look.ui(12, .semibold))
                    .foregroundStyle(selected ? look.onLamp : look.text(scheme))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(selected ? look.lamp : look.card2(scheme)))
                Text(kindLabel).font(look.ui(12)).foregroundStyle(soft)
            }
        }
        .padding(.vertical, look.rowPadding + 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(MobileLibrary.citation(hit)). \(hit.text)")
    }

    private var kindLabel: String {
        if MobileLibrary.isNote(hit) { return "Note" }
        switch hit.kind { case "highlight": return "Highlight"; case "comment": return "Comment"; default: return "Paper" }
    }
}

struct CopyMenu: View {
    let hit: Hit
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel

    var body: some View {
        Button("Copy Quote and Citation") { model.show(library.copy(hit, mode: .quote)) }
        Button("Copy Citation") { model.show(library.copy(hit, mode: .citation)) }
        if MobileLibrary.format == "apa" { Button("Copy Narrative") { model.show(library.copy(hit, mode: .narrative)) } }
    }
}

/// The detail column: the chosen passage with its actions and its page, a chosen document, or a settings page.
struct DetailColumn: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if model.section == .settings {
                SettingsPage(page: model.settingsPage)
            } else if model.section == .matrix, let d = library.docs.first(where: { $0.id == model.selectedDoc }) {
                MatrixDetail(doc: d)
            } else if model.section == .ask {
                AskDetail()
            } else if model.section == .drafts {
                if drafts.selected != nil { DraftEditor() } else { placeholder("Choose a draft or start a new one.") }
            } else if model.section == .matrix {
                placeholder("Choose a paper to fill in its row of the matrix.")
            } else if [.all, .papers, .notes, .reading, .dashboard].contains(model.section) {
                if let d = library.docs.first(where: { $0.id == model.selectedDoc }) {
                    DocumentDetail(doc: d)
                } else {
                    placeholder("Choose a paper or a note to see it here.")
                }
            } else if let h = model.selectedHit, model.section == .search || model.section == .highlights {
                VStack(alignment: .leading, spacing: 14) {
                    PassageCard(hit: h)
                    if MobileLibrary.isNote(h) {
                        Spacer()
                    } else if FileManager.default.fileExists(atPath: h.path) {
                        PDFPageView(url: URL(fileURLWithPath: h.path), pageIndex: h.pageIndex, passage: h.text)
                            .readingSurface(look.effectiveSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .accessibilityLabel("Page \(h.pageLabel ?? "") of \(h.title)")
                    } else {
                        VStack(spacing: 10) {
                            Text("This PDF is no longer in your folder.")
                            Button("Update Library") { library.update() }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(20)
                .navigationTitle(h.title)
                .inlineTitle()
            } else {
                placeholder("Choose a passage to see it on its page.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(look.content(scheme))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(look.ui(16)).foregroundStyle(look.muted(scheme)).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PassageCard: View {
    let hit: Hit
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The evidence card: the one dark card of the detail column, the quote on it, the highlighter button to copy.
        VStack(alignment: .leading, spacing: 14) {
            Text("Selected passage").font(look.ui(13, .semibold)).foregroundStyle(Desk.onDark2)
            HStack(alignment: .top, spacing: 14) {
                Capsule().fill(look.lamp).frame(width: 4).accessibilityHidden(true)
                Text("\u{201C}\(hit.text)\u{201D}")
                    .font(look.reading(20)).lineSpacing(look.leading)
                    .foregroundStyle(Desk.onDark)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(MobileLibrary.citation(hit, narrative: true)).font(look.ui(15, .semibold)).foregroundStyle(Desk.onDark)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { primary; secondary }
                VStack(alignment: .leading, spacing: 8) { primary; HStack(spacing: 8) { secondary } }
            }
            Text("Drag the quote into your paper, or press and hold a result for more formats.")
                .font(look.ui(13)).foregroundStyle(Desk.onDark2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.darkCard(scheme)))
        .draggable(MobileLibrary.text(hit, mode: .quote))
    }

    private var primary: some View {
        Button { model.show(library.copy(hit, mode: .quote)) } label: { Label("Copy Quote and Citation", systemImage: "quote.opening") }
            .buttonStyle(DeskButtonStyle(fill: look.lamp, text: look.onLamp))
            .keyboardShortcut(.return, modifiers: [])
    }

    @ViewBuilder private var secondary: some View {
        Button("Citation") { model.show(library.copy(hit, mode: .citation)) }
            .buttonStyle(OnDarkButtonStyle()).keyboardShortcut(.return, modifiers: .command)
        if !MobileLibrary.isNote(hit) && look.citationFormat == "apa" {
            Button("Narrative") { model.show(library.copy(hit, mode: .narrative)) }
                .buttonStyle(OnDarkButtonStyle()).keyboardShortcut(.return, modifiers: .option)
        }
        if let link = MobileLibrary.link(hit) {
            Button { Pasteboard.put(link); model.show("Link copied") } label: { Image(systemName: "link") }
                .buttonStyle(OnDarkButtonStyle()).accessibilityLabel("Copy a passage link to this page")
        }
        ShareLink(item: MobileLibrary.text(hit, mode: .quote)) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(OnDarkButtonStyle()).accessibilityLabel("Share passage")
    }
}

/// A quiet button on a dark card: paper text on a faint paper fill.
struct OnDarkButtonStyle: ButtonStyle {
    /// Read when the parent draws, so a new Dynamic Type size changes the style value and SwiftUI draws it again.
    var scale: CGFloat = Theme.type
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15 * scale, weight: .semibold))   // follows Dynamic Type like the serif titles
            .padding(.horizontal, 14).frame(minWidth: 48, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Desk.onDark.opacity(configuration.isPressed ? 0.22 : 0.12)))
            .foregroundStyle(Desk.onDark)
            .contentShape(Rectangle())
    }
}

/// A paper or a note chosen in All Documents, Papers or Notes: its reference, its actions and a page.
struct DocumentDetail: View {
    let doc: DocRow
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @EnvironmentObject var lookup: MobileLookup
    @Environment(\.colorScheme) private var scheme
    @StateObject private var page = Box(0)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(doc.title).font(Theme.serif(24)).foregroundStyle(look.text(scheme)).fixedSize(horizontal: false, vertical: true)
                Text([doc.byline, "\(doc.passages) passages", doc.annotations == 1 ? "1 highlight" : doc.annotations > 1 ? "\(doc.annotations) highlights" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(look.ui(15)).foregroundStyle(look.muted(scheme))
                if !doc.isNote {
                    Text(MobileLibrary.citation(doc)).font(look.ui(15, .semibold)).foregroundStyle(look.text(scheme))
                    if let entry = library.referenceEntry(doc) {
                        entry.reduce(Text("")) { $0 + ($1.1 ? Text($1.0).italic() : Text($1.0)) }
                            .font(look.ui(14)).foregroundStyle(look.muted(scheme)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ReferenceGap(doc: doc)
                    // one row where it fits; in a narrow window the two named buttons, then the two symbols, and
                    // only then one button a row (large text)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { named; symbols }
                        VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) { named }; HStack(spacing: 8) { symbols } }
                        VStack(alignment: .leading, spacing: 8) { named; HStack(spacing: 8) { symbols } }
                    }
                    StudyCard(doc: doc)
                }
            }
            if doc.isNote {
                ScrollView {
                    Text(Extract.noteText(at: URL(fileURLWithPath: doc.path)) ?? "This note cannot be shown here.")
                        .font(look.reading(17)).lineSpacing(look.leading).foregroundStyle(look.readingText(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        .padding(14)
                }
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.readingBG(scheme)))
            } else if FileManager.default.fileExists(atPath: doc.path) {
                PDFPageView(url: URL(fileURLWithPath: doc.path), pageIndex: page.value, passage: nil)
                    .readingSurface(look.effectiveSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else {
                Text("This PDF is no longer in your folder.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .navigationTitle(doc.title)
        .inlineTitle()
        .modifier(FindOnlineFlow(lookup: lookup, show: model.show))
        // a passage://open link may name the page as printed on it
        .task(id: "\(doc.id)|\(model.docPage ?? "")") {
            if let label = model.docPage, let i = await library.pageIndex(docID: doc.id, label: label) { page.value = i }
            else { page.value = 0 }
        }
    }

    @ViewBuilder private var named: some View {
        Button("Copy Citation") {
            Pasteboard.put(MobileLibrary.citation(doc))
            model.show("Citation copied")
        }
        .buttonStyle(DeskButtonStyle(fill: look.accent, text: look.onAccent))
        Button("Literature Note") {
            Task { model.show(MobileLibrary.message(await library.writeLiteratureNote(doc))) }
        }
        .buttonStyle(DeskButtonStyle(fill: look.card(scheme), text: look.text(scheme)))
    }

    @ViewBuilder private var symbols: some View {
        Button { Pasteboard.put(PassageLink.open(key: doc.citekey).absoluteString); model.show("Link copied") } label: {
            Image(systemName: "link")
        }
        .buttonStyle(DeskButtonStyle(fill: look.card(scheme), text: look.text(scheme))).accessibilityLabel("Copy a passage link to this paper")
        ShareLink(item: URL(fileURLWithPath: doc.path)) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(DeskButtonStyle(fill: look.card(scheme), text: look.text(scheme))).accessibilityLabel("Open the PDF in another app")
    }
}
