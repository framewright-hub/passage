import SwiftUI
import AppKit

@MainActor
final class MapModel: ObservableObject {
    static let shared = MapModel()
    @Published var layout = PaperMap.Layout(nodes: [], edges: [])
    @Published var loading = false
    @Published var built = false
    @Published var focus: Int64?

    func build(_ lib: Library) {
        guard !loading else { return }
        loading = true
        lib.paperMap { [self] l in layout = l; loading = false; built = true }
    }

    func neighbours(of id: Int64) -> Set<Int64> {
        Set(layout.edges.compactMap { $0.a == id ? $0.b : ($0.b == id ? $0.a : nil) })
    }
}

/// Left pane: the works on the map, grouped by what they are about.
struct MapSidebar: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var map = MapModel.shared

    var groups: [[Int64]] { PaperMap.groups(ids: map.layout.nodes.map { $0.id }, edges: map.layout.edges) }

    var body: some View {
        List {
            if !map.built {
                Text("Building the map from the meaning of your papers…").foregroundStyle(.secondary)
            } else if map.layout.nodes.isEmpty {
                Text("Index at least two papers to see how they relate.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { i, ids in
                    SwiftUI.Section(ids.count > 1 ? "Group \(i + 1) · \(ids.count) works" : "On their own") {
                        ForEach(ids, id: \.self) { id in
                            if let d = lib.docs.first(where: { $0.id == id }) {
                                Button { map.focus = id } label: {
                                    Text(d.title).lineLimit(2).font(.callout)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("Map of Works")
        .onAppear { map.build(lib) }
    }
}

/// The map: a point per work, a line between works that are about the same things, a click to open the work.
struct MapCanvas: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var map = MapModel.shared
    @ObservedObject var look = Appearance.shared
    @State private var compare: (DocRow, DocRow)?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let pos: [Int64: CGPoint] = Dictionary(uniqueKeysWithValues: map.layout.nodes.map { ($0.id, CGPoint(x: $0.x * w, y: $0.y * h)) })
            let near = map.focus.map { map.neighbours(of: $0) } ?? []
            ZStack {
                Canvas { ctx, _ in
                    for e in map.layout.edges {
                        guard let a = pos[e.a], let b = pos[e.b] else { continue }
                        var p = Path(); p.move(to: a); p.addLine(to: b)
                        let lit = map.focus == e.a || map.focus == e.b
                        ctx.stroke(p, with: .color(lit ? look.accent : Color.secondary.opacity(0.35)), lineWidth: lit ? 2 : 0.5 + (e.similarity - 0.6) * 4)
                    }
                }
                ForEach(map.layout.nodes, id: \.id) { n in
                    if let d = lib.docs.first(where: { $0.id == n.id }), let pt = pos[n.id] {
                        let on = map.focus == n.id, linked = near.contains(n.id)
                        VStack(spacing: 2) {
                            Circle().fill(on || linked ? look.accent : Color.secondary).frame(width: on ? 14 : 10, height: on ? 14 : 10)
                            Text(shortLabel(d)).font(.caption2).lineLimit(1).frame(maxWidth: 120)
                                .opacity(map.focus == nil || on || linked ? 1 : 0.45)
                        }
                        .position(pt)
                        .onTapGesture(count: 2) { model.selectedDoc = d.id; model.section = .papers }
                        .onTapGesture { map.focus = on ? nil : n.id }
                        .help("\(d.title)\nDouble-click to open.")
                    }
                }
            }
        }
        .padding(30)
        .background(.background)
        .overlay(alignment: .topLeading) {
            Text("Works are placed by what they are about, computed on this Mac. Click one to see its neighbours, double-click to open it.")
                .font(.caption).foregroundStyle(.secondary).padding(10)
        }
        .safeAreaInset(edge: .bottom) {
            if let f = map.focus, let d = lib.docs.first(where: { $0.id == f }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(d.title).font(.callout.bold()).lineLimit(1)
                    let near = map.neighbours(of: f).compactMap { id in lib.docs.first { $0.id == id } }
                    if near.isEmpty { Text("No close neighbours.").font(.caption).foregroundStyle(.secondary) }
                    else {
                        HStack { Text("Compare side by side with:").font(.caption).foregroundStyle(.secondary)
                            ForEach(near.prefix(4), id: \.id) { n in Button(shortLabel(n)) { compare = (d, n) }.controlSize(.small) } }
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
            }
        }
        .sheet(isPresented: Binding(get: { compare != nil }, set: { if !$0 { compare = nil } })) {
            if let c = compare { CompareWorksView(lib: lib, a: c.0, b: c.1) }
        }
        .onAppear { map.build(lib) }
    }

    func shortLabel(_ d: DocRow) -> String {
        let who = d.authors.first.map { $0.split(separator: ",").first.map(String.init) ?? $0 } ?? ""
        return [who, d.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ").isEmpty ? d.title : [who, d.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Synthesis matrix: works against themes (topic tags from the on-device reading, and thesis chapters).
struct SynthesisView: View {
    @ObservedObject var lib: Library
    @ObservedObject var digests = Digests.shared
    @ObservedObject var chapters = Chapters.shared

    var table: Synthesis {
        Synthesis.build(hits: lib.annotations,
                        tags: { digests.digest($0)?.tags ?? [] },
                        chapterOf: { chapters.book.chapter(of: $0)?.name })
    }

    var body: some View {
        let t = table
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Synthesis").font(.title2.bold())
                Spacer()
                Button { export(t) } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }.disabled(t.rows.isEmpty)
            }
            if t.rows.isEmpty {
                ContentUnavailableView("Nothing to compare yet", systemImage: "tablecells",
                    description: Text("File highlights under thesis chapters, or right-click highlights and choose Summarize and tag on this Mac. Works and themes appear here."))
            } else {
                ScrollView([.horizontal, .vertical]) {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            Text("Work").bold()
                            ForEach(t.columns, id: \.self) { Text($0).bold().font(.caption).frame(width: 90, alignment: .center).lineLimit(2) }
                        }
                        Divider()
                        ForEach(t.rows, id: \.citekey) { r in
                            GridRow {
                                Text(lib.docs.first { $0.citekey == r.citekey }.map { lib.citation($0) } ?? r.title)
                                    .font(.callout).frame(width: 190, alignment: .leading).lineLimit(2)
                                ForEach(Array(r.cells.enumerated()), id: \.offset) { _, c in
                                    Text(c == 0 ? "" : "\(c)").frame(width: 90)
                                        .background(c == 0 ? Color.clear : Appearance.shared.accent.opacity(min(0.15 + Double(c) * 0.15, 0.7)), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
    }

    func export(_ t: Synthesis) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "synthesis.csv"
        guard p.runModal() == .OK, let url = p.url else { return }
        let csv = t.csv { key in lib.docs.first { $0.citekey == key }.map { lib.citation($0) } ?? key }
        try? csv.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Two works next to each other, with the passages that say nearly the same linked across (like LiquidText's links).
struct CompareWorksView: View {
    @ObservedObject var lib: Library
    let a: DocRow, b: DocRow
    @State private var pairs: [(Hit, Hit, Double)]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Where they overlap").font(.title3.bold()); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            HStack(alignment: .top) {
                Text(a.title).font(.callout.bold()).frame(maxWidth: .infinity, alignment: .leading)
                Text(b.title).font(.callout.bold()).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            if let pairs {
                if pairs.isEmpty { Text("No passages with a close match.").foregroundStyle(.secondary) }
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                            HStack(alignment: .top, spacing: 8) {
                                passage(p.0)
                                Image(systemName: "arrow.left.and.right").foregroundStyle(Appearance.shared.accent)
                                    .help("Similarity \(Int(p.2 * 100))%")
                                passage(p.1)
                            }
                        }
                    }
                }
            } else { ProgressView("Comparing on this Mac…") }
        }
        .padding(20).frame(width: 820, height: 560)
        .onAppear { lib.relatedPassages(a.id, b.id) { pairs = $0 } }
    }

    func passage(_ h: Hit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(h.text).font(.callout).lineLimit(8)
            Text(lib.citation(h)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
