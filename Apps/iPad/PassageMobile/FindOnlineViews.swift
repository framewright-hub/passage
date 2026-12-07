import SwiftUI

/// The line under a paper's reference when it is incomplete, with Find Online (as on the Mac).
struct ReferenceGap: View {
    let doc: DocRow
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var lookup: MobileLookup
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let r = library.references()[doc.citekey], case let gaps = References.gaps(r), !gaps.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { note(r, gaps); Spacer(minLength: 0); button }
                VStack(alignment: .leading, spacing: 10) { note(r, gaps); button }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.card2(scheme)))
        }
    }

    private func note(_ r: RefMeta, _ gaps: [String]) -> some View {
        Label {
            Text(r.source == "index" ? "Only the name and year from the PDF are known for the reference list."
                                     : "Missing for the reference list: " + gaps.joined(separator: ", ") + ".")
                .font(look.ui(14)).foregroundStyle(look.text(scheme)).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(look.danger(scheme))
        }
    }

    @ViewBuilder private var button: some View {
        let busy = lookup.looking.contains(doc.citekey)
        Button { lookup.start(doc.citekey) } label: {
            HStack(spacing: 8) {
                if busy { ProgressView() }
                Text(busy ? "Looking Up\u{2026}" : "Find Online\u{2026}")
            }
        }
        .buttonStyle(DeskButtonStyle(fill: look.card(scheme), text: look.text(scheme)))
        .disabled(busy)
        .accessibilityHint("Looks up the missing details at Crossref. You see them before anything is kept.")
    }
}

/// The permission question, the found details for confirmation, and the outcome as a toast.
struct FindOnlineFlow: ViewModifier {
    @ObservedObject var lookup: MobileLookup
    var show: (String) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Look up this paper at Crossref?",
                   isPresented: Binding(get: { lookup.asking != nil }, set: { if !$0 { lookup.answer(false) } })) {
                Button("Look Up") { lookup.answer(true) }
                Button("Look Up, Don't Ask Again") { lookup.answer(true, always: true) }
                Button("Cancel", role: .cancel) { lookup.answer(false) }
            } message: {
                Text(MobileLookup.consentText)
            }
            .sheet(item: $lookup.proposal) { p in ProposalSheet(proposal: p, lookup: lookup) }
            .onChange(of: lookup.message) { _, m in
                guard let m else { return }
                show(m); lookup.message = nil
            }
    }
}

/// What Crossref found, field by field, before anything is kept.
struct ProposalSheet: View {
    let proposal: MobileLookup.Proposal
    @ObservedObject var lookup: MobileLookup
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(proposal.found.title + (proposal.found.year.map { " (\($0))" } ?? ""))
                        .font(Theme.serif(19)).foregroundStyle(look.text(scheme)).fixedSize(horizontal: false, vertical: true)
                    ForEach(proposal.changes, id: \.0) { field, now, after in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field).font(look.ui(13, .semibold)).muted()
                            Text(now.isEmpty ? "Now: empty" : "Now: \(now)").font(look.ui(14)).muted()
                                .fixedSize(horizontal: false, vertical: true)
                            Text("After: \(after)").font(look.ui(15)).foregroundStyle(look.text(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.card(scheme)))
                        .accessibilityElement(children: .combine)
                    }
                    Text("Only empty fields are filled. Your .bib files stay as they are; the details are kept in Passage on this iPad and can be removed in Settings, Library.")
                        .font(look.ui(13)).muted().fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .background(look.content(scheme))
            .navigationTitle("Found at Crossref")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { lookup.proposal = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Add These Details") { lookup.keep(proposal) } }
            }
        }
    }
}
