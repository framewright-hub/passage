import SwiftUI
import UniformTypeIdentifiers

/// The middle column: search field, filters and results. In a compact window it is the whole app.
struct ResultsColumn: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        switch model.section {
        case .search, .highlights: searchList
        case .all, .papers, .notes: DocumentList(filter: model.section)
        case .copied: CopiedList()
        case .settings: SettingsView()
        }
    }

    private var searchList: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.indigo).accessibilityHidden(true)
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
            .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.indigo, lineWidth: 2))

            HStack(spacing: 6) {
                ForEach([("all", "All"), ("papers", "Papers"), ("highlights", "Highlights"), ("notes", "Notes")], id: \.0) { key, label in
                    Button(label) { model.filter = key }
                        .font(.subheadline.weight(model.filter == key ? .semibold : .regular))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Capsule().fill(model.filter == key ? Theme.selection(scheme) : .clear))
                        .overlay(Capsule().strokeBorder(model.filter == key ? Theme.indigo : Color.secondary.opacity(0.4)))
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
                            .fill(model.selected == h.chunkID ? Theme.selection(scheme) : .clear))
                        .accessibilityAddTraits(model.selected == h.chunkID ? .isSelected : [])
                        .contextMenu { CopyMenu(hit: h) }
                }
                .listStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
        .navigationTitle("Search")
        .inlineTitle()
        .onAppear { focused = model.query.isEmpty }
        .task(id: model.query + "|" + model.filter) {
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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hit.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(hit.text).font(.callout).lineLimit(4)
            HStack(spacing: 6) {
                Text(MobileLibrary.citation(hit)).font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4)))
                Text(kindLabel).font(.caption).foregroundStyle(Theme.secondaryText(scheme))
            }
        }
        .padding(.vertical, 6)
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
        Button("Copy Narrative") { model.show(library.copy(hit, mode: .narrative)) }
    }
}

/// The detail column: the chosen passage with its actions, and its page.
struct DetailColumn: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if [.all, .papers, .notes].contains(model.section) {
            if let d = library.docs.first(where: { $0.id == model.selectedDoc }) {
                DocumentDetail(doc: d)
            } else {
                Text("Choose a paper or a note to see it here.")
                    .foregroundStyle(Theme.secondaryText(scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let h = model.selectedHit, model.section == .search || model.section == .highlights {
            VStack(alignment: .leading, spacing: 14) {
                PassageCard(hit: h)
                if MobileLibrary.isNote(h) {
                    Spacer()
                } else if FileManager.default.fileExists(atPath: h.path) {
                    PDFPageView(url: URL(fileURLWithPath: h.path), pageIndex: h.pageIndex, passage: h.text)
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
            Text("Choose a passage to see it on its page.")
                .foregroundStyle(Theme.secondaryText(scheme))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PassageCard: View {
    let hit: Hit
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SELECTED PASSAGE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(Theme.secondaryText(scheme))
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(Theme.indigo).frame(width: 3).accessibilityHidden(true)
                Text("\u{201C}\(hit.text)\u{201D}").font(Theme.quote).lineSpacing(5).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(MobileLibrary.citation(hit, narrative: true)).font(.subheadline.weight(.semibold))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { primary; secondary }
                VStack(alignment: .leading, spacing: 8) { primary; HStack(spacing: 8) { secondary } }
            }
            Text("Drag the quote into your paper, or press and hold a result for more formats.")
                .font(.footnote).foregroundStyle(Theme.secondaryText(scheme))
        }
        .padding(.vertical, 18).padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.0)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.25)))
        .draggable(MobileLibrary.text(hit, mode: .quote))
    }

    private var primary: some View {
        Button("Copy Quote and Citation") { model.show(library.copy(hit, mode: .quote)) }
            .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: [])
    }

    @ViewBuilder private var secondary: some View {
        Button("Citation") { model.show(library.copy(hit, mode: .citation)) }
            .buttonStyle(.bordered).keyboardShortcut(.return, modifiers: .command)
        if !MobileLibrary.isNote(hit) {
            Button("Narrative") { model.show(library.copy(hit, mode: .narrative)) }
                .buttonStyle(.bordered).keyboardShortcut(.return, modifiers: .option)
        }
        ShareLink(item: MobileLibrary.text(hit, mode: .quote)) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(.bordered).accessibilityLabel("Share passage")
    }
}

/// A paper or a note chosen in All Documents, Papers or Notes: its reference and its first page.
struct DocumentDetail: View {
    let doc: DocRow
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(doc.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text([doc.byline, "\(doc.passages) passages", doc.annotations > 0 ? "\(doc.annotations) highlights" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.secondaryText(scheme))
                if !doc.isNote {
                    Text(Citation.format("apa", citekey: doc.citekey, authors: doc.authors, year: doc.year, page: nil, title: doc.title))
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        Button("Copy Citation") {
                            Pasteboard.put(Citation.format("apa", citekey: doc.citekey, authors: doc.authors, year: doc.year, page: nil, title: doc.title))
                            model.show("Citation copied")
                        }
                        .buttonStyle(.borderedProminent)
                        ShareLink(item: URL(fileURLWithPath: doc.path)) { Label("Open In", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.bordered)
                    }
                }
            }
            if doc.isNote {
                ScrollView {
                    Text((try? String(contentsOfFile: doc.path, encoding: .utf8)) ?? "This note cannot be shown here.")
                        .font(.body).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
            } else if FileManager.default.fileExists(atPath: doc.path) {
                PDFPageView(url: URL(fileURLWithPath: doc.path), pageIndex: 0, passage: nil)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                Text("This PDF is no longer in your folder.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .navigationTitle(doc.title)
        .inlineTitle()
    }
}
