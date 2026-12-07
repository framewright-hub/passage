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
        .background(look.style == nil ? Color.clear : look.content(scheme))
    }

    private var searchList: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.accent).accessibilityHidden(true)
                TextField("Describe the passage in your own words", text: $model.query)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.run(on: library) } }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 12).fill(look.card(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(look.accent, lineWidth: 2))

            HStack(spacing: 6) {
                ForEach([("all", "All"), ("papers", "Papers"), ("highlights", "Highlights"), ("notes", "Notes")], id: \.0) { key, label in
                    Button(label) { model.filter = key }
                        .font(.subheadline.weight(model.filter == key ? .semibold : .regular))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Capsule().fill(model.filter == key ? look.selection(scheme) : .clear))
                        .overlay(Capsule().strokeBorder(model.filter == key ? look.accent : Color.secondary.opacity(0.4)))
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.filter == key ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if model.searched {
                    Text("\(model.results.count)").font(.footnote).monospacedDigit().foregroundStyle(Theme.secondaryText(scheme))
                        .accessibilityLabel("\(model.results.count) results")
                }
            }

            if model.results.isEmpty {
                emptyState.frame(maxHeight: .infinity, alignment: .top)
            } else {
                List(model.results, id: \.chunkID) { h in
                    Button { model.choose(h) } label: { ResultRow(hit: h).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .listRowBackground(RoundedRectangle(cornerRadius: 12)
                            .fill(model.selected == h.chunkID ? look.selection(scheme) : .clear))
                        .accessibilityAddTraits(model.selected == h.chunkID ? .isSelected : [])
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
                .foregroundStyle(Theme.secondaryText(scheme)).padding(.top, 24)
        } else if library.usingSample {
            Button("Try: are confident witnesses usually right") { model.query = "are confident witnesses usually right" }
                .padding(.top, 24)
        }
    }
}

struct ResultRow: View {
    let hit: Hit
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: look.compact ? 3 : 6) {
            Text(hit.title).font(look.ui(14, .semibold)).lineLimit(1)
            Text(hit.text).font(look.ui(15)).lineLimit(look.compact ? 3 : 4)
            HStack(spacing: 6) {
                Text(MobileLibrary.citation(hit)).font(look.ui(12))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4)))
                Text(kindLabel).font(look.ui(12)).foregroundStyle(Theme.secondaryText(scheme))
            }
        }
        .padding(.vertical, look.rowPadding)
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
                            .clipShape(RoundedRectangle(cornerRadius: 14))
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
        .background(look.style == nil ? Color.clear : look.content(scheme))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.secondaryText(scheme)).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PassageCard: View {
    let hit: Hit
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SELECTED PASSAGE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(Theme.secondaryText(scheme))
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(look.accent).frame(width: 3).accessibilityHidden(true)
                Text("\u{201C}\(hit.text)\u{201D}")
                    .font(look.reading(19)).lineSpacing(look.leading)
                    .foregroundStyle(look.readingText(scheme))
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(look.readingBG(scheme)))
            Text(MobileLibrary.citation(hit, narrative: true)).font(look.ui(15, .semibold))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { primary; secondary }
                VStack(alignment: .leading, spacing: 8) { primary; HStack(spacing: 8) { secondary } }
            }
            Text("Drag the quote into your paper, or press and hold a result for more formats.")
                .font(.footnote).foregroundStyle(Theme.secondaryText(scheme))
        }
        .padding(.vertical, 18).padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 14).fill(look.card(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.25)))
        .draggable(MobileLibrary.text(hit, mode: .quote))
    }

    private var primary: some View {
        Button("Copy Quote and Citation") { model.show(library.copy(hit, mode: .quote)) }
            .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: [])
            .foregroundStyle(look.onAccent)
    }

    @ViewBuilder private var secondary: some View {
        Button("Citation") { model.show(library.copy(hit, mode: .citation)) }
            .buttonStyle(.bordered).keyboardShortcut(.return, modifiers: .command)
        if !MobileLibrary.isNote(hit) && look.citationFormat == "apa" {
            Button("Narrative") { model.show(library.copy(hit, mode: .narrative)) }
                .buttonStyle(.bordered).keyboardShortcut(.return, modifiers: .option)
        }
        if let link = MobileLibrary.link(hit) {
            Button { Pasteboard.put(link); model.show("Link copied") } label: { Image(systemName: "link") }
                .buttonStyle(.bordered).accessibilityLabel("Copy a passage link to this page")
        }
        ShareLink(item: MobileLibrary.text(hit, mode: .quote)) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(.bordered).accessibilityLabel("Share passage")
    }
}

/// A paper or a note chosen in All Documents, Papers or Notes: its reference, its actions and a page.
struct DocumentDetail: View {
    let doc: DocRow
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var page = Box(0)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(doc.title).font(look.ui(20, .semibold)).fixedSize(horizontal: false, vertical: true)
                Text([doc.byline, "\(doc.passages) passages", doc.annotations == 1 ? "1 highlight" : doc.annotations > 1 ? "\(doc.annotations) highlights" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(look.ui(15)).foregroundStyle(Theme.secondaryText(scheme))
                if !doc.isNote {
                    Text(MobileLibrary.citation(doc)).font(look.ui(15, .semibold))
                    if let entry = library.referenceEntry(doc) {
                        entry.reduce(Text("")) { $0 + ($1.1 ? Text($1.0).italic() : Text($1.0)) }
                            .font(look.ui(14)).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { actions }
                        VStack(alignment: .leading, spacing: 8) { actions }
                    }
                    StudyCard(doc: doc)
                }
            }
            if doc.isNote {
                ScrollView {
                    Text((try? String(contentsOfFile: doc.path, encoding: .utf8)) ?? "This note cannot be shown here.")
                        .font(look.reading(17)).lineSpacing(look.leading).foregroundStyle(look.readingText(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        .padding(14)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(look.readingBG(scheme)))
            } else if FileManager.default.fileExists(atPath: doc.path) {
                PDFPageView(url: URL(fileURLWithPath: doc.path), pageIndex: page.value, passage: nil)
                    .readingSurface(look.effectiveSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                Text("This PDF is no longer in your folder.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .navigationTitle(doc.title)
        .inlineTitle()
        // a passage://open link may name the page as printed on it
        .task(id: "\(doc.id)|\(model.docPage ?? "")") {
            if let label = model.docPage, let i = await library.pageIndex(docID: doc.id, label: label) { page.value = i }
            else { page.value = 0 }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Copy Citation") {
            Pasteboard.put(MobileLibrary.citation(doc))
            model.show("Citation copied")
        }
        .buttonStyle(.borderedProminent).foregroundStyle(look.onAccent)
        Button("Literature Note") {
            Task { model.show(MobileLibrary.message(await library.writeLiteratureNote(doc))) }
        }
        .buttonStyle(.bordered)
        Button { Pasteboard.put(PassageLink.open(key: doc.citekey).absoluteString); model.show("Link copied") } label: {
            Image(systemName: "link")
        }
        .buttonStyle(.bordered).accessibilityLabel("Copy a passage link to this paper")
        ShareLink(item: URL(fileURLWithPath: doc.path)) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(.bordered).accessibilityLabel("Open the PDF in another app")
    }
}
