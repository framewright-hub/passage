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
            SourceRow(source: .bib, detail: "Optional. Gives exact authors, years and citation keys.") { picking.value = .bib }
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
    let filter: AppSection

    var body: some View {
        List(docs) { d in
            Button { model.choose(d) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.title).font(.headline).lineLimit(2)
                    Text([d.byline, "\(d.passages) passages"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(RoundedRectangle(cornerRadius: 12)
                .fill(model.selectedDoc == d.id ? Theme.selectionLight : .clear))
            .accessibilityAddTraits(model.selectedDoc == d.id ? .isSelected : [])
        }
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

    var body: some View {
        List(library.copied) { c in
            Button {
                Pasteboard.put(c.text); model.show("Copied again")
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.text).lineLimit(3)
                    Text(c.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if library.copied.isEmpty { Text("What you copy appears here, so you can build a reference list later.").foregroundStyle(.secondary).padding() } }
        .navigationTitle("Copied")
    }
}

struct SettingsView: View {
    @EnvironmentObject var library: MobileLibrary
    @StateObject private var picking = Box<MobileLibrary.Source?>(nil)

    var body: some View {
        Form {
            SwiftUI.Section("Library") {
                ForEach(MobileLibrary.Source.allCases, id: \.self) { s in sourceRow(s) }
                Button("Update Library") { library.update() }
                if library.usingSample {
                    Text("You are looking at the sample library. Every paper, author and number in it is made up.").font(.footnote)
                }
            }
            SwiftUI.Section("Privacy") {
                Text("Your papers, notes and the search index stay on this iPad. Passage has no account and sends nothing.")
                    .font(.footnote)
            }
            SwiftUI.Section("About") { Text("Passage \(appVersion)") }
        }
        .navigationTitle("Settings")
        .modifier(SourcePicker(picking: picking, library: library))
    }

    private func sourceRow(_ s: MobileLibrary.Source) -> some View {
        let chosen: URL? = library.folders[s]
        return HStack {
            VStack(alignment: .leading) {
                Text(s.label)
                Text(chosen?.lastPathComponent ?? "Not chosen").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(chosen == nil ? "Choose" : "Change") { picking.value = s }
            if chosen != nil && s != .pdfs {
                Button("Remove", role: .destructive) { library.forget(s) }
            }
        }
    }
}
