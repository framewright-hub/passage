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

/// What the Synthesis table has open: a theme, a work, or one cell.
final class SynthesisModel: ObservableObject {
    static let shared = SynthesisModel()
    enum Focus: Equatable { case none, column(String), work(String), cell(String, String) }
    enum Sort: String, CaseIterable { case title = "Title", year = "Year", total = "Most highlights" }
    @Published var focus: Focus = .none
    @Published var mode: Synthesis.Mode = .both
    @Published var sort: Sort = .title
    @Published var filter = ""
}

/// Left column of Synthesis: the themes, with how many highlights each holds. A click opens the theme.
struct SynthesisSidebar: View {
    @ObservedObject var lib: Library
    @ObservedObject var syn = SynthesisModel.shared
    @ObservedObject var digests = Digests.shared
    @ObservedObject var chapters = Chapters.shared

    var table: Synthesis { SynthesisView.table(lib: lib, mode: syn.mode, maxColumns: 60) }

    var body: some View {
        let t = table
        VStack(alignment: .leading, spacing: 0) {
            Picker("Themes", selection: $syn.mode) { ForEach(Synthesis.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding(10)
            Divider()
            if t.columns.isEmpty {
                ContentUnavailableView("No themes yet", systemImage: "square.grid.3x3.topleft.filled",
                    description: Text("File highlights under thesis chapters, or summarize and tag them."))
            } else {
                List(selection: Binding(get: { if case .column(let c) = syn.focus { return c } else { return nil } },
                                        set: { syn.focus = $0.map { .column($0) } ?? .none })) {
                    let chaps = t.columns.indices.filter { Synthesis.isChapter(t.columns[$0]) }
                    let tags = t.columns.indices.filter { !Synthesis.isChapter(t.columns[$0]) }
                    if !chaps.isEmpty {
                        SwiftUI.Section("Thesis chapters") { ForEach(chaps, id: \.self) { row(t, $0) } }
                    }
                    if !tags.isEmpty {
                        SwiftUI.Section("Topic tags") { ForEach(tags, id: \.self) { row(t, $0) } }
                    }
                }
            }
        }
    }

    func row(_ t: Synthesis, _ i: Int) -> some View {
        HStack {
            Text(t.columns[i]).lineLimit(2)
            Spacer()
            Text("\(t.total(column: i))").font(.caption).foregroundStyle(.secondary)
        }.tag(t.columns[i])
    }
}

/// Synthesis matrix: works against themes. Every part opens: a theme, a work, a cell, and from there the highlight in its PDF.
struct SynthesisView: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var syn = SynthesisModel.shared
    @ObservedObject var digests = Digests.shared
    @ObservedObject var chapters = Chapters.shared

    static func table(lib: Library, mode: Synthesis.Mode, maxColumns: Int = 20) -> Synthesis {
        Synthesis.build(hits: lib.annotations,
                        tags: { Digests.shared.digest($0)?.tags ?? [] },
                        chapterOf: { Chapters.shared.book.chapter(of: $0)?.name },
                        maxColumns: maxColumns, mode: mode)
    }

    func rows(_ t: Synthesis) -> [Synthesis.Row] {
        var r = t.rows
        let q = syn.filter.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { r = r.filter { label($0).lowercased().contains(q) || $0.title.lowercased().contains(q) } }
        func year(_ k: String) -> String { lib.docs.first { $0.citekey == k }?.year ?? "" }
        switch syn.sort {
        case .title: break
        case .year: r.sort { year($0.citekey) != year($1.citekey) ? year($0.citekey) < year($1.citekey) : $0.title < $1.title }
        case .total: r.sort { $0.total != $1.total ? $0.total > $1.total : $0.title < $1.title }
        }
        return r
    }

    func label(_ r: Synthesis.Row) -> String { lib.docs.first { $0.citekey == r.citekey }.map { lib.citation($0) } ?? r.title }
    func hit(_ id: Int64) -> Hit? { lib.annotations.first { $0.chunkID == id } }

    var body: some View {
        let t = SynthesisView.table(lib: lib, mode: syn.mode)
        let rs = rows(t)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Synthesis").font(.title2.bold())
                Spacer()
                TextField("Filter works", text: $syn.filter).textFieldStyle(.roundedBorder).frame(width: 160)
                Picker("Sort", selection: $syn.sort) { ForEach(SynthesisModel.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.frame(width: 180)
                Menu {
                    Button("CSV (counts)") { export(t, markdown: false) }
                    Button("Markdown (with quotes)") { export(t, markdown: true) }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }.disabled(t.rows.isEmpty).fixedSize()
            }.padding([.horizontal, .top], 20).padding(.bottom, 10)
            if t.rows.isEmpty {
                ContentUnavailableView("Nothing to compare yet", systemImage: "tablecells",
                    description: Text("File highlights under thesis chapters, or right-click highlights and choose Summarize and tag on this Mac. Works and themes appear here."))
            } else {
                VSplitView {
                    ScrollView([.horizontal, .vertical]) { grid(t, rs).padding(20) }.frame(minHeight: 180)
                    detail(t).frame(minHeight: 160)
                }
            }
        }
    }

    func grid(_ t: Synthesis, _ rs: [Synthesis.Row]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
            GridRow {
                Text("Work").bold().frame(width: 190, alignment: .leading)
                ForEach(t.columns, id: \.self) { c in
                    Button { syn.focus = .column(c) } label: {
                        Text(c).font(.caption.bold()).lineLimit(3).multilineTextAlignment(.center).frame(width: 84, height: 44)
                    }.buttonStyle(.plain).help("Open every highlight on this theme")
                    .background(syn.focus == .column(c) ? Appearance.shared.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 4))
                }
                Text("All").font(.caption.bold()).frame(width: 40)
            }
            Divider()
            ForEach(rs, id: \.citekey) { r in
                GridRow {
                    Button { syn.focus = .work(r.citekey) } label: {
                        Text(label(r)).font(.callout).lineLimit(2).frame(width: 190, alignment: .leading)
                    }.buttonStyle(.plain).help(r.title)
                    .background(syn.focus == .work(r.citekey) ? Appearance.shared.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    ForEach(Array(r.cells.enumerated()), id: \.offset) { i, c in
                        let selected = syn.focus == .cell(r.citekey, t.columns[i])
                        Button { if c > 0 { syn.focus = .cell(r.citekey, t.columns[i]) } } label: {
                            Text(c == 0 ? "·" : "\(c)").foregroundStyle(c == 0 ? Color.secondary.opacity(0.4) : .primary)
                                .frame(width: 84, height: 24)
                                .background(c == 0 ? Color.clear : Appearance.shared.accent.opacity(min(0.15 + Double(c) * 0.15, 0.7)), in: RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Color.primary : .clear, lineWidth: 1.5))
                        }.buttonStyle(.plain).disabled(c == 0).help(c == 0 ? "" : "Show these \(c) highlight\(c == 1 ? "" : "s")")
                    }
                    Text("\(r.total)").font(.caption).foregroundStyle(.secondary).frame(width: 40)
                }
            }
            Divider()
            GridRow {
                Text("Total").font(.caption.bold())
                ForEach(t.columns.indices, id: \.self) { i in Text("\(rs.reduce(0) { $0 + $1.cells[i] })").font(.caption).foregroundStyle(.secondary).frame(width: 84) }
                Text("")
            }
        }
    }

    /// The highlights behind whatever is selected, each with its comment, its reading and a way into the PDF.
    func detail(_ t: Synthesis) -> some View {
        var title = "Select a cell, a work or a theme"
        var items: [(String, Int64)] = []
        switch syn.focus {
        case .none: break
        case .column(let c):
            if let i = t.columns.firstIndex(of: c) { title = "\(c): all works"; items = t.hits(inColumn: i).map { ($0.citekey, $0.id) } }
        case .work(let k):
            if let r = t.rows.first(where: { $0.citekey == k }) {
                title = "\(label(r)): all themes"
                var seen = Set<Int64>()
                items = r.hits.flatMap { $0 }.filter { seen.insert($0).inserted }.map { (k, $0) }
            }
        case .cell(let k, let c):
            if let r = t.rows.first(where: { $0.citekey == k }), let i = t.columns.firstIndex(of: c) { title = "\(label(r)) on \(c)"; items = r.hits[i].map { (k, $0) } }
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(items.count) highlight\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).padding(.vertical, 8)
            Divider()
            if items.isEmpty {
                Text("Click a number to see the highlights counted in it, a work name to see everything from that work, or a column heading to see a theme across all works.")
                    .font(.callout).foregroundStyle(.secondary).padding(20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                            if let h = hit(it.1) { card(h, showWork: { if case .cell = syn.focus { return false } else { return true } }()) }
                        }
                    }.padding(20)
                }
            }
        }
    }

    func card(_ h: Hit, showWork: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Appearance.shared.highlight.opacity(0.8)).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                if showWork { Text(h.title).font(.caption.bold()).foregroundStyle(.secondary).lineLimit(1) }
                Text("\u{201C}\(h.text)\u{201D}").font(.callout).textSelection(.enabled)
                if let c = h.comment, !c.isEmpty { Text(c).font(.caption).foregroundStyle(.secondary) }
                DigestBlock(hit: h, lib: lib)
                HStack(spacing: 8) {
                    Text(lib.citation(h)).font(.caption).foregroundStyle(.secondary)
                    if let c = chapters.book.chapter(of: h) { Label(c.name, systemImage: "bookmark.fill").font(.caption).foregroundStyle(Appearance.shared.accent) }
                    Spacer()
                    Button("Open highlight") { model.selectedHit = h.chunkID; model.section = .highlights }.controlSize(.small)
                    Button("Open PDF") { NSWorkspace.shared.open(URL(fileURLWithPath: h.path)) }.controlSize(.small)
                }
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }

    func export(_ t: Synthesis, markdown: Bool) {
        let p = NSSavePanel()
        p.nameFieldStringValue = markdown ? "synthesis.md" : "synthesis.csv"
        guard p.runModal() == .OK, let url = p.url else { return }
        if !markdown {
            let csv = t.csv { key in lib.docs.first { $0.citekey == key }.map { lib.citation($0) } ?? key }
            try? csv.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        var md = "# Synthesis\n\n"
        for (i, c) in t.columns.enumerated() {
            md += "## \(c)\n\n"
            for (k, id) in t.hits(inColumn: i) {
                guard let h = hit(id) else { continue }
                _ = k
                md += "> \(h.text.replacingOccurrences(of: "\n", with: " "))\n>\n> \(lib.citation(h))\n"
                if let cm = h.comment, !cm.isEmpty { md += "\nMy note: \(cm)\n" }
                md += "\n"
            }
        }
        try? md.write(to: url, atomically: true, encoding: .utf8)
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
