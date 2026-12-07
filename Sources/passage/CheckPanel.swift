import SwiftUI

struct CheckPanel: View {
    let items: [CheckItem]
    /// Called when a finding that points into the draft is clicked.
    var onSelect: (CheckItem) -> Void = { _ in }
    @State private var hover: UUID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Check before handing in").font(.headline)
                Spacer()
                let e = items.filter { $0.level == .error }.count, w = items.filter { $0.level == .warning }.count
                Text("\(e) to fix · \(w) to review").font(.caption).foregroundStyle(.secondary)
            }
            if items.contains(where: { $0.anchor != nil }) {
                Text("Click a finding to jump to it in the draft.").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { i in row(i) }
                }
            }
            Text("Passage compares quotes with the text of your PDFs. It does not judge whether a source supports your claim.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 440, height: 400)
    }

    @ViewBuilder private func row(_ i: CheckItem) -> some View {
        let content = HStack(alignment: .top, spacing: 8) {
            Image(systemName: i.level == .ok ? "checkmark.circle.fill" : i.level == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                .foregroundStyle(i.level == .ok ? Appearance.shared.success : i.level == .warning ? .orange : Appearance.shared.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.title).font(.callout.weight(.medium)).multilineTextAlignment(.leading)
                Text(i.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if i.anchor != nil {
                Image(systemName: "arrow.right.circle").foregroundStyle(hover == i.id ? Appearance.shared.accent : Color.secondary.opacity(0.6))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover == i.id && i.anchor != nil ? Appearance.shared.accent.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        if i.anchor != nil {
            Button { onSelect(i) } label: { content }
                .buttonStyle(.plain)
                .onHover { on in if on { hover = i.id } else if hover == i.id { hover = nil } }
                .help("Show this in the draft")
        } else {
            content
        }
    }
}
