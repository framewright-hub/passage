import SwiftUI

/// Find Sources (Writer toolbar): which sentences of the draft have no source, which cited works are far from the
/// sentence that cites them, and passages from the library that could be cited. Everything is matched on this Mac.
final class ClaimsModel: ObservableObject {
    @Published var findings: [Claims.Finding] = []
    @Published var running = false
    @Published var ran = false
    @Published var filter = "attention"

    func run(text: String, lib: Library) {
        running = true
        lib.analyzeClaims(text) { [weak self] f in self?.findings = f; self?.running = false; self?.ran = true }
    }

    var shown: [Claims.Finding] {
        switch filter {
        case "attention": return findings.filter { [.needsSource, .noSourceFound, .weak, .noEvidence].contains($0.status) }
        case "supported": return findings.filter { $0.status == .supported }
        default: return findings
        }
    }
}

struct ClaimsPanel: View {
    @ObservedObject var model: ClaimsModel
    @ObservedObject var drafts: Drafts
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    var onShow: (Claims.Finding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Find Sources").font(.headline)
                Spacer()
                Button { model.run(text: drafts.text, lib: lib) } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                    .controlSize(.small).disabled(model.running)
            }
            Text("Passage reads each sentence and looks for passages about the same thing in your library. A match means the topic fits, not that the source proves your claim: read the passage before you cite it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                chip("attention", "To review", model.findings.filter { [.needsSource, .noSourceFound, .weak, .noEvidence].contains($0.status) }.count)
                chip("supported", "Supported", model.findings.filter { $0.status == .supported }.count)
                chip("all", "All", model.findings.count)
            }
            if model.running {
                HStack { ProgressView().controlSize(.small); Text("Reading your draft\u{2026}").font(.callout) }.padding(.vertical, 20)
            } else if model.shown.isEmpty {
                Text(model.ran ? (model.filter == "attention" ? "Nothing to review: every sentence that sounds like a claim has a source close to it."
                                                              : "Nothing here.") : "")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.shown) { f in row(f) }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 520, height: 520)
        .onAppear { if !model.ran { model.run(text: drafts.text, lib: lib) } }
    }

    func chip(_ id: String, _ title: String, _ n: Int) -> some View {
        Button { model.filter = id } label: {
            Text("\(title) \(n)").font(look.ui(12, .medium)).padding(.horizontal, 10).padding(.vertical, 3)
                .background(Capsule().fill(model.filter == id ? look.accent.opacity(0.18) : .clear))
                .overlay(Capsule().stroke(model.filter == id ? look.accent : Color.secondary.opacity(0.35)))
        }.buttonStyle(.plain)
    }

    func label(_ s: Claims.Status) -> (String, String, Color) {
        switch s {
        case .supported: return ("checkmark.circle.fill", "A cited work is close to this sentence", look.success)
        case .weak: return ("questionmark.circle.fill", "Cited, but the match is loose: check it", .orange)
        case .noEvidence: return ("exclamationmark.triangle.fill", "Nothing in the cited work is close to this sentence", look.danger)
        case .unchecked: return ("doc.questionmark", "Cited work has no PDF to compare with", .secondary)
        case .needsSource: return ("plus.circle.fill", "No source yet; your library has passages on this", look.accent)
        case .noSourceFound: return ("exclamationmark.circle.fill", "Sounds like a claim, and nothing in your library matches", .orange)
        }
    }

    func row(_ f: Claims.Finding) -> some View {
        let l = label(f.status)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: l.0).foregroundStyle(l.2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.sentence.plain).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Text(l.1).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { onShow(f) } label: { Image(systemName: "arrow.right.circle") }.buttonStyle(.plain).help("Show this sentence in the draft")
            }
            ForEach(f.evidence.prefix(2), id: \.chunkID) { h in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\u{201C}\(h.text.prefix(200))\u{201D}").font(look.reading(13)).foregroundStyle(.secondary)
                    HStack {
                        Text("\(lib.citation(h))").font(.caption.weight(.medium))
                        Spacer()
                        if f.status == .needsSource || f.status == .weak || f.status == .noEvidence {
                            Button("Add Citation") { add(h, to: f) }.controlSize(.small)
                        }
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 4)
    }

    func add(_ h: Hit, to f: Claims.Finding) {
        let cite = "[@\(h.citekey)" + (h.pageLabel.map { ", p. \($0)" } ?? "") + "]"
        if let t = Claims.inserting(citation: cite, into: drafts.text, after: f.sentence) { drafts.text = t; model.run(text: t, lib: lib) }
    }
}

/// Compare Views (search header): passages on the same question from different works that point in opposite directions.
struct DisagreementPanel: View {
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    let hits: [Hit]
    @State private var pairs: [Disagreement.Pair]?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare Views").font(.headline)
            Text("Looks for results on the same question that point in opposite directions. It compares wording, not findings, so read both passages before you write that sources disagree.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let pairs {
                if pairs.isEmpty {
                    Text("No pair of results points in opposite directions.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 16)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(pairs) { p in
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(p.reason, systemImage: "arrow.left.arrow.right").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                    side(p.a); side(p.b)
                                }
                                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
                            }
                        }
                    }
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Comparing\u{2026}").font(.callout) }.padding(.vertical, 16)
            }
        }
        .padding(14).frame(width: 520, height: 460)
        .onAppear { lib.compareViews(hits) { pairs = $0 } }
    }

    func side(_ h: Hit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\u{201C}\(h.text.prefix(220))\u{201D}").font(look.reading(13))
            Text(lib.citation(h)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
    }
}
