import SwiftUI
import AppKit

/// Digests of highlights made by Apple's on-device model, kept in digests.json next to the index.
@MainActor
final class Digests: ObservableObject {
    static let shared = Digests()
    @Published private(set) var stamp = 0
    @Published var working: Set<String> = []
    @Published var error: String?
    private lazy var book = DigestBook(url: Library.shared.supportDir.appendingPathComponent("digests.json"))

    /// Adds readings that ship with the sample library, and takes them away again.
    func add(_ items: [String: PassageDigest]) { for (k, d) in items { book.set(d, for: k) }; stamp += 1 }
    func remove(keys: [String]) { book.remove(keys: keys); stamp += 1 }
    func clear() { book.remove(keys: Array(book.all.keys)); stamp += 1 }

    func digest(_ h: Hit) -> PassageDigest? { book.digest(for: HitKey.stable(h)) }
    var all: [String: PassageDigest] { book.all }

    func read(_ h: Hit, lib: Library) {
        let key = HitKey.stable(h)
        guard !working.contains(key) else { return }
        working.insert(key); error = nil
        let text = h.comment.map { h.text + "\n\nStudent's comment: " + $0 } ?? h.text
        let cite = lib.citation(h)
        Task {
            do {
                let d = try await OnDeviceDigest.digest(passage: text, citation: cite)
                book.set(d, for: key); stamp += 1
            } catch { self.error = error.localizedDescription }
            working.remove(key)
        }
    }
}

/// The reading of one highlight, shown under it, or the button that asks for one.
struct DigestBlock: View {
    let hit: Hit
    @ObservedObject var lib: Library
    @ObservedObject var digests = Digests.shared

    var body: some View {
        if let d = digests.digest(hit) {
            VStack(alignment: .leading, spacing: 4) {
                Label(d.summary, systemImage: "sparkles").font(.callout)
                ForEach([("Claim", d.thesis), ("Method", d.method), ("Results", d.results)], id: \.0) { name, text in
                    if PassageDigest.isStated(text) {
                        Text("\(Text(name + ": ").bold())\(text)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !d.tags.isEmpty {
                    Text(d.tags.map { "#" + $0 }.joined(separator: "  ")).font(.caption).foregroundStyle(Appearance.shared.accent)
                }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        } else if digests.working.contains(HitKey.stable(hit)) {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Reading on this Mac…").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Menu item for a highlight: read it with the on-device model.
struct ReadOnDeviceMenu: View {
    let hit: Hit
    @ObservedObject var lib: Library
    var body: some View {
        let st = OnDeviceDigest.isAvailable()
        Button { Digests.shared.read(hit, lib: lib) } label: { Label("Summarize and tag on this Mac", systemImage: "sparkles") }
            .disabled(!st.ok)
            .help(st.ok ? "Apple Intelligence reads this passage on your Mac. Nothing is sent anywhere." : st.message)
    }
}
