import SwiftUI
import UniformTypeIdentifiers

/// First launch: where the papers are, or the sample library (DESIGN.md, States).
struct SetupView: View {
    @EnvironmentObject var library: MobileLibrary
    @StateObject private var picking = Box<MobileLibrary.Source?>(nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Where are your papers?").font(.system(.largeTitle, design: .serif).weight(.semibold))
            Text("Passage reads them where they are. Nothing is uploaded, and the search index stays on this iPad.")
                .foregroundStyle(.secondary)
            SourceRow(source: .pdfs, detail: "Required. iCloud Drive, OneDrive, Google Drive or On My iPad.") { picking.value = .pdfs }
            SourceRow(source: .bib, detail: "Optional. Full references for papers, and for literature notes.") { picking.value = .bib }
            SourceRow(source: .notes, detail: "Optional. Markdown and text notes are searched too.") { picking.value = .notes }
            Button("Look around with the sample library") { library.useSample() }
        }
        .frame(maxWidth: 560)
        .padding(32)
        .modifier(SourcePicker(picking: picking, library: library))
    }
}

struct SourceRow: View {
    @EnvironmentObject var library: MobileLibrary
    let source: MobileLibrary.Source
    let detail: String
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                Image(systemName: library.folders[source] == nil ? "folder" : "checkmark.circle.fill")
                    .font(.title2).foregroundStyle(Theme.indigo).frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.label).font(.headline)
                    Text(library.folders[source]?.lastPathComponent ?? detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text(library.folders[source] == nil ? "Choose" : "Change").font(.subheadline.weight(.semibold))
            }
            .padding(14).frame(minHeight: 72)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }
}

struct DocumentList: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    let filter: AppSection

    var body: some View {
        List(docs) { d in
            Button { model.choose(d) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.title).font(Theme.serif(17)).foregroundStyle(look.text(scheme)).lineLimit(2)
                    Text([d.byline, "\(d.passages) passages"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(look.muted(scheme))
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .deskRow(model.selectedDoc == d.id, look, scheme)
            .accessibilityAddTraits(model.selectedDoc == d.id ? .isSelected : [])
        }
        .scrollContentBackground(.hidden).background(look.content(scheme))
        .navigationTitle(filter.label)
    }

    private var docs: [DocRow] {
        switch filter {
        case .papers: return library.docs.filter { !$0.isNote }
        case .notes: return library.docs.filter(\.isNote)
        default: return library.docs
        }
    }
}

struct CopiedList: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        List(library.copied) { c in
            Button {
                Pasteboard.put(c.text); model.show("Copied again")
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.text).font(look.reading(16)).foregroundStyle(look.text(scheme)).lineLimit(3)
                    Text(c.title).font(.caption).foregroundStyle(look.muted(scheme))
                }
                .padding(.vertical, look.rowPadding).padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .deskRow(false, look, scheme)
        }
        // inset like Drafts and the Reading List: the default style ran the cards to the window's edges in a
        // narrow window
        .listStyle(.insetGrouped)
        .overlay { if library.copied.isEmpty { Text("What you copy appears here, so you can build a reference list later.").foregroundStyle(.secondary).padding() } }
        .scrollContentBackground(.hidden).background(look.content(scheme))
        .navigationTitle("Copied")
    }
}
