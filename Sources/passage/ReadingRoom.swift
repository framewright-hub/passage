import SwiftUI
import AppKit

// The Reading Room (0.12): navigation in a bar at the top, the paper on the left, the quote, its citation and the
// other results on the right. Every text here comes from the library; nothing is written in as an example.

// MARK: - Small parts

/// Small capitals above a title: "PAPER / PAGE 2". `warn` is a last part in the warning colour ("2 DAYS LATE").
struct Kicker: View {
    let parts: [String]
    var warn: String? = nil
    @ObservedObject var look = Appearance.shared
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 { Text("/") }
                Text(p.uppercased())
            }
            if let warn {
                if !parts.isEmpty { Text("/") }
                Text(warn.uppercased()).foregroundStyle(look.danger)
            }
        }
        .font(look.ui(11.5, .semibold)).tracking(1.8).foregroundStyle(look.muted).lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A hairline between regions.
struct Rule: View {
    var vertical = false
    @ObservedObject var look = Appearance.shared
    var body: some View {
        Rectangle().fill(look.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// "Reading list >": a text link with a chevron.
struct ChevronLink: View {
    let title: String
    let action: () -> Void
    @ObservedObject var look = Appearance.shared
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(look.ui(14, .semibold))
                Image(systemName: "chevron.right").font(.system(size: 10.5 * look.scale, weight: .semibold))
            }
            .foregroundStyle(look.accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Paper Citation mark of the brand (design/brand/set-2), tinted like text.
struct BrandMark: View {
    var size: CGFloat = 22
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"), let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }()
    var body: some View {
        if let img = BrandMark.image {
            Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: "quote.opening").font(.system(size: size * 0.8, weight: .bold))
        }
    }
}

// MARK: - Top bar

/// The groups of the old sidebar as menus in one bar: Search, Dashboard, Library, Your Work, Plan, Write.
struct TopBar: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var study = Study.shared
    @ObservedObject var drafts = Drafts.shared
    @ObservedObject var ai = Assistant.shared
    @ObservedObject var updater = Updater.shared
    @ObservedObject var look = Appearance.shared

    static let height: CGFloat = 56

    struct Item: Identifiable {
        let title: String, icon: String, section: SidebarSection
        var count: Int? = nil
        var id: String { title }
    }

    var library: [Item] {
        let papers = lib.docs.filter { !$0.isNote }.count
        return [Item(title: "All Documents", icon: "books.vertical", section: .all, count: lib.docs.count),
                Item(title: "Papers", icon: "doc.richtext", section: .papers, count: papers),
                Item(title: "Notes", icon: "note.text", section: .notes, count: lib.docs.count - papers)]
    }
    var work: [Item] {
        [Item(title: "Highlights", icon: "highlighter", section: .highlights, count: lib.annotations.count),
         Item(title: "Copied", icon: "doc.on.clipboard", section: .copied, count: lib.history.count)]
    }
    var plan: [Item] {
        [Item(title: "Reading List", icon: "calendar.badge.clock", section: .reading, count: study.overdueCount),
         Item(title: "Literature Matrix", icon: "tablecells", section: .matrix),
         Item(title: "Map of Works", icon: "point.3.connected.trianglepath.dotted", section: .map),
         Item(title: "Synthesis", icon: "square.grid.3x3.topleft.filled", section: .synthesis)]
    }
    var write: [Item] {
        [Item(title: "Drafts", icon: "square.and.pencil", section: .drafts, count: drafts.items.count),
         Item(title: "Ask Your Library", icon: "bubble.left.and.text.bubble.right", section: .ask, count: ai.history.count)]
    }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 84)   // the window's close, minimise and zoom buttons
            HStack(spacing: 7) {
                BrandMark(size: 22).foregroundStyle(look.tint)
                Text("Passage").font(look.title(21, .semibold)).foregroundStyle(look.ink).lineLimit(1)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Passage")
            .layoutPriority(-1)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                tabButton("Search", .search).help("Search (Command-F)")
                tabButton("Dashboard", .dashboard)
                group("Library", library)
                group("Your Work", work)
                group("Plan", plan)
                group("Write", write)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            status
            Button { model.settingsCategory = nil; model.section = .settings } label: {
                HStack(spacing: 6) {
                    if updater.available != nil {
                        Text("Update").font(look.ui(11.5, .semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(look.tint)).foregroundStyle(.white)
                    }
                    Image(systemName: "gearshape").font(.system(size: 15 * look.scale))
                        .foregroundStyle(model.section == .settings ? look.accent : look.ink)
                }
                .frame(minWidth: 30, minHeight: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help(updater.available != nil ? "Settings: an update is ready (Command-Comma)" : "Settings (Command-Comma)")
            .accessibilityLabel("Settings")
            .padding(.trailing, 16)
        }
        .frame(height: TopBar.height)
        .overlay(alignment: .bottom) { Rule() }
    }

    /// Progress of the index while it is read, or its problem; nothing when the library is up to date.
    @ViewBuilder var status: some View {
        if lib.indexing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(lib.progressTotal > 0 ? "Reading \(lib.progressDone) of \(lib.progressTotal)" : "Checking library\u{2026}")
                    .font(look.ui(12)).foregroundStyle(look.muted).monospacedDigit().lineLimit(1)
            }
            .padding(.trailing, 10)
        } else if let p = lib.problem {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(look.danger).help(p).padding(.trailing, 10)
                .accessibilityLabel(p)
        }
    }

    func label(_ title: String, active: Bool, chevron: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(look.ui(14.5, .semibold))
            if chevron { Image(systemName: "chevron.down").font(.system(size: 10 * look.scale, weight: .semibold)) }
        }
        .foregroundStyle(active ? look.accent : look.ink)
        .padding(.horizontal, 12)
        .frame(height: TopBar.height)
        .overlay(alignment: .bottom) { if active { Rectangle().fill(look.tint).frame(height: 2.5) } }
        .contentShape(Rectangle())
    }

    func tabButton(_ title: String, _ section: SidebarSection) -> some View {
        Button { model.section = section; if section == .search { model.focusSearch += 1 } } label: {
            label(title, active: model.section == section, chevron: false)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.section == section ? .isSelected : [])
    }

    func group(_ title: String, _ items: [Item]) -> some View {
        let current = items.first { $0.section == model.section }
        return Menu {
            ForEach(items) { it in
                Button { model.section = it.section } label: { Label(it.title, systemImage: it.icon) }
                    .badge(it.count ?? 0)
            }
        } label: {
            label(title, active: current != nil, chevron: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(current.map { "\(title), \($0.title)" } ?? title)
    }
}

// MARK: - Two panes with a divider that can be dragged

struct PaneSplit<Leading: View, Trailing: View>: View {
    var minLeading: CGFloat = 320
    var minTrailing: CGFloat = 360
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing
    @AppStorage private var fraction: Double
    @State private var dragStart: Double?
    @State private var hovering = false
    @ObservedObject var look = Appearance.shared

    /// `key` names the saved position; `fraction` is the share of the width the left pane starts with.
    init(key: String, fraction: Double, minLeading: CGFloat = 320, minTrailing: CGFloat = 360,
         @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        _fraction = AppStorage(wrappedValue: fraction, "split." + key)
        self.minLeading = minLeading; self.minTrailing = minTrailing
        self.leading = leading; self.trailing = trailing
    }

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let lead = max(min(minLeading, w * 0.45), min(w - minTrailing - 9, w * fraction))
            HStack(spacing: 0) {
                leading().frame(width: lead)
                ZStack {
                    Color.clear.frame(width: 9).contentShape(Rectangle())
                    Rule(vertical: true).padding(.vertical, 24)
                }
                .onHover { inside in
                    if inside, !hovering { NSCursor.resizeLeftRight.push(); hovering = true }
                    else if !inside, hovering { NSCursor.pop(); hovering = false }
                }
                .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        if dragStart == nil { dragStart = Double(lead / w) }
                        let x = CGFloat(dragStart ?? fraction) * w + v.translation.width
                        fraction = Double(max(minLeading, min(w - minTrailing, x)) / w)
                    }
                    .onEnded { _ in dragStart = nil })
                .accessibilityHidden(true)
                trailing().frame(width: max(w - lead - 9, 1)).clipped()
            }
        }
    }
}

// MARK: - Search

/// Query words (4 letters or more) shown in bold in a passage.
func markedPassage(_ text: String, query: String, bold: Font) -> AttributedString {
    var a = AttributedString(text)
    let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 4 }
    guard !words.isEmpty else { return a }
    let lower = text.lowercased()
    guard lower.count == text.count else { return a }   // a letter whose lowercase form has another length: no marks
    for w in Set(words) {
        let stem = String(w.prefix(max(4, w.count - 2)))
        var from = lower.startIndex
        while let r = lower.range(of: stem, range: from..<lower.endIndex) {
            var end = r.upperBound
            while end < lower.endIndex, lower[end].isLetter { end = lower.index(after: end) }
            let start = lower.distance(from: lower.startIndex, to: r.lowerBound), len = lower.distance(from: r.lowerBound, to: end)
            let lo = a.index(a.startIndex, offsetByCharacters: start)
            let hi = a.index(lo, offsetByCharacters: len)
            a[lo..<hi].font = bold
            from = end
        }
    }
    return a
}

extension Hit {
    /// "Haldane & Okonkwo (2018)", or the title when the authors are not known.
    var bylineYear: String {
        let who = DocRow(id: 0, source: "", path: "", title: "", authors: authors, year: nil, citekey: "", passages: 0, annotations: 0).byline
        let s = [who.isEmpty ? nil : who, year.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        return s.isEmpty ? title : s
    }
}

/// The search field, the kinds of result, the years and Compare Views, in one row that does not wrap.
struct SearchBar: View {
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    @ObservedObject var voice = VoiceSearch.shared
    @FocusState private var focused: Bool
    @State private var showCompare = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                field.frame(minWidth: 220, idealWidth: 464, maxWidth: 464)
                HStack(spacing: 4) {
                    ForEach([("all", "All"), ("papers", "Papers"), ("highlights", "Highlights"), ("notes", "Notes")], id: \.0) { id, title in
                        let on = model.filter == id
                        Button { model.filter = id } label: {
                            Text(title).font(look.ui(14, .semibold)).lineLimit(1)
                                .padding(.horizontal, 13).padding(.vertical, 6)
                                .foregroundStyle(on ? look.paper : look.ink)
                                .background(RoundedRectangle(cornerRadius: 7).fill(on ? look.ink : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).fixedSize()
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                YearFilterMenu(model: model)
                Spacer(minLength: 4)
                if model.searched && model.shownResults.count >= 2 {
                    Button { showCompare = true } label: {
                        Text("Compare Views").font(look.ui(14, .semibold)).foregroundStyle(look.accent).lineLimit(1).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).fixedSize()
                    .help("Find results that point in opposite directions")
                    .popover(isPresented: $showCompare, arrowEdge: .bottom) { DisagreementPanel(lib: Library.shared, hits: model.shownResults) }
                }
            }
            if let m = voice.message { Label(m, systemImage: "mic.slash").font(look.ui(12)).foregroundStyle(look.danger) }
        }
        .padding(.horizontal, 44).padding(.vertical, 18)
        .onAppear { focused = true }
        .onChange(of: model.focusSearch) { _, _ in focused = true }
    }

    var field: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(look.accent).font(look.ui(14))
            TextField("Describe the passage you remember", text: $model.query)
                .textFieldStyle(.plain).font(look.ui(15)).foregroundStyle(look.ink).focused($focused)
                .onSubmit { model.runSearch(model.query) }
                .onKeyPress(.downArrow) { model.step(1); return .handled }
                .onKeyPress(.upArrow) { model.step(-1); return .handled }
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(look.accent) }
                    .buttonStyle(.plain).help("Clear").accessibilityLabel("Clear")
            }
            if voice.enabled {
                Button {
                    voice.toggle { text, final in model.query = text; if final { model.runSearch(text) } }
                } label: { Image(systemName: voice.listening ? "mic.fill" : "mic").foregroundStyle(voice.listening ? look.danger : look.muted) }
                    .buttonStyle(.plain).help(voice.listening ? "Stop listening" : "Say what you remember")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 9).fill(look.styled ? look.palette.card : Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(focused ? look.tint : look.muted.opacity(0.55), lineWidth: focused ? 1.5 : 1))
    }
}

/// Left pane: what the passage is from, its title and the page itself with the passage marked.
struct PaperPane: View {
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    let hit: Hit

    var isPDF: Bool { hit.path.lowercased().hasSuffix(".pdf") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Kicker(parts: [lib.isNote(hit) ? "Note" : "Paper", hit.pageLabel.map { "Page \($0)" }].compactMap { $0 })
                Spacer()
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: hit.path)) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 14 * look.scale, weight: .medium)).foregroundStyle(look.ink)
                        .frame(width: 26, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Open in the default app").accessibilityLabel("Open in the default app")
            }
            Text(hit.title).font(look.title(30)).foregroundStyle(look.ink)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.top, 10).padding(.bottom, 22)
            Group {
                if isPDF {
                    PDFKitView(path: hit.path, pageIndex: hit.pageIndex, passage: hit.text, surface: look.effectiveSurface)
                } else {
                    NoteText(lib: lib, path: hit.path, focus: hit.text)
                }
            }
            .overlay(Rectangle().stroke(look.line, lineWidth: 1))
            .frame(maxHeight: .infinity)
        }
        .padding(.leading, 44).padding(.trailing, 30).padding(.top, 28)
    }
}

/// Copy, Add to Draft and More for one passage; used next to the quote in Search and in Highlights.
struct PassageActions: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    let hit: Hit

    private var copyButton: some View {
        Button { model.show(flash: lib.copy(hit, mode: 0)) } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc").font(look.ui(12))
                Text(lib.isNote(hit) ? "Copy Note" : "Copy Quote and Citation").font(look.ui(13, .semibold))
                Text("\u{21E7}\u{2318}C").font(look.ui(11)).opacity(0.85)
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).fixedSize()
    }

    private var moreMenu: some View {
        Menu {
            Button("Copy Citation Only") { model.show(flash: lib.copy(hit, mode: 1)) }
            if lib.format == "apa" {
                Button("Copy Narrative Citation, e.g. Smith and Lee (2021, p. 4)") { model.show(flash: lib.copy(hit, mode: 2)) }
            }
            if !hit.citekey.isEmpty {
                Divider()
                Button("Copy Link to This Page") {
                    let url = PassageLink.open(key: hit.citekey, page: hit.pageLabel ?? hit.pageIndex.map { String($0 + 1) })
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    model.show(flash: "Link copied")
                }
            }
        } label: { Text("More").font(look.ui(12.5)) }
            .menuStyle(.button).controlSize(.large).fixedSize()
            .help("Citation only (\u{2325}\u{2318}C), narrative citation, or a passage:// link for Obsidian, Word or Shortcuts")
    }

    private var addButton: some View { AddToDraftButton(drafts: Drafts.shared, hit: hit, model: model).controlSize(.large) }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if lib.isNote(hit) {
                copyButton
            } else {
                // one row when the pane is wide enough, two when it is narrow (a small window or a dragged divider)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { copyButton; addButton; moreMenu }
                    VStack(alignment: .leading, spacing: 8) { copyButton; HStack(spacing: 8) { addButton; moreMenu } }
                }
            }
            Spacer(minLength: 0)
        }
        // Shift-Command-C and Option-Command-C are in MainView and copy `model.displayedHit`
    }
}

/// The selected passage in full, who wrote it and where, and what can be done with it.
struct QuoteBlock: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    let hit: Hit
    @State private var expanded = false

    /// "Journal, 18(2), 101-124" when the reference is known.
    var source: String? {
        guard let r = lib.refs[hit.citekey], let c = r.container, !c.isEmpty else { return nil }
        var s = c
        if let v = r.volume, !v.isEmpty { s += ", \(v)"; if let i = r.issue, !i.isEmpty { s += "(\(i))" } }
        if let p = r.pages, !p.isEmpty { s += ", " + p.replacingOccurrences(of: "--", with: "\u{2013}") }
        return s
    }
    /// a very long passage is folded so the other results stay in reach
    var long: Bool { hit.text.count > 700 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Kicker(parts: [hit.kind == "highlight" ? "Your highlight" : (lib.isNote(hit) ? "Your note" : "Selected passage")])
            Group {
                if hit.kind == "table" {
                    Text(hit.text).font(.system(size: 12 * look.scale, design: .monospaced)).foregroundStyle(look.ink)
                    Label("Table read from the page image. Check it against the PDF before you quote it.", systemImage: "tablecells")
                        .font(look.ui(12)).foregroundStyle(look.danger).padding(.top, 8)
                } else {
                    Text("\u{201C}\(hit.text)\u{201D}").font(look.reading(20.5)).lineSpacing(look.leading + 2)
                        .foregroundStyle(look.ink).lineLimit(long && !expanded ? 9 : nil)
                }
            }
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
            if long && hit.kind != "table" {
                Button(expanded ? "Show less" : "Show the whole passage") { expanded.toggle() }
                    .buttonStyle(.plain).font(look.ui(13, .semibold)).foregroundStyle(look.accent).padding(.top, 8)
            }
            if let c = hit.comment {
                Label(c, systemImage: "text.bubble").font(look.ui(13.5)).foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(lib.isNote(hit) ? hit.title : hit.bylineYear).font(look.ui(14.5, .semibold)).foregroundStyle(look.ink)
                if let source { Text(source).font(look.ui(13.5)).foregroundStyle(look.muted).lineLimit(2) }
            }
            .padding(.top, 20)
            PassageActions(lib: lib, model: model, hit: hit).padding(.top, 16)
            ContextBlock(lib: lib, hit: hit).padding(.top, 14)
        }
        .onChange(of: hit.chunkID) { _, _ in expanded = false }
    }
}

/// One of the other results: who, where on which page, and the words that matched.
struct ResultLine: View {
    @ObservedObject var lib: Library
    @ObservedObject var look = Appearance.shared
    let hit: Hit
    let query: String
    let selected: Bool
    let action: () -> Void

    var icon: String {
        if lib.isNote(hit) { return "note.text" }
        switch hit.kind {
        case "highlight": return "highlighter"
        case "comment": return "text.bubble"
        case "table": return "tablecells"
        default: return "doc.richtext"
        }
    }
    var kind: String? {
        if lib.isNote(hit) { return "Note" }
        switch hit.kind {
        case "highlight": return "Highlight"
        case "comment": return "Comment"
        case "table": return "Table"
        default: return nil
        }
    }
    var meta: String { [kind, hit.pageLabel.map { "p. \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ") }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon).font(look.ui(12.5)).foregroundStyle(look.accent).frame(width: 16)
                    Text(lib.isNote(hit) ? hit.title : hit.bylineYear).font(look.ui(14, .semibold)).foregroundStyle(look.accent).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(meta).font(look.ui(13.5, .semibold)).foregroundStyle(look.accent).lineLimit(1).fixedSize()
                }
                if hit.kind == "table" {
                    Text(hit.text).font(.system(size: 11.5 * look.scale, design: .monospaced)).foregroundStyle(look.ink).lineLimit(look.compact ? 3 : 5)
                } else {
                    Text(markedPassage(hit.text, query: query, bold: look.ui(14.5, .bold))).font(look.ui(14.5)).lineSpacing(look.leading * 0.6)
                        .foregroundStyle(look.ink).lineLimit(look.compact ? 2 : 3)
                }
                if let c = hit.comment { Text(c).font(look.ui(13)).foregroundStyle(look.muted).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, look.compact ? 9 : 14).padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? look.soft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Right pane of Search: the quote, then every result of the question.
struct QuotePane: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    let hit: Hit

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    QuoteBlock(lib: lib, model: model, hit: hit).id("quote")
                    Rule().padding(.top, 22)
                    HStack {
                        Text("\(model.shownResults.count) result\(model.shownResults.count == 1 ? "" : "s")")
                            .font(look.ui(14.5, .semibold)).foregroundStyle(look.ink).monospacedDigit()
                        Spacer()
                        StepButtons(model: model)
                    }
                    .padding(.top, 16).padding(.bottom, 6)
                    ForEach(model.shownResults) { h in
                        ResultLine(lib: lib, hit: h, query: model.query, selected: h.id == hit.id) { model.selectedHit = h.id }
                            .padding(.horizontal, -10)
                        Rule()
                    }
                }
                .padding(.leading, 30).padding(.trailing, 44).padding(.top, 28).padding(.bottom, 28)
            }
            // a newly chosen result is read from the top of the quote
            .onChange(of: hit.chunkID) { _, _ in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("quote", anchor: .top) } }
        }
    }
}

/// Previous and next passage, for the mouse (the keyboard has Command-Up and Command-Down).
struct StepButtons: View {
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    var body: some View {
        HStack(spacing: 0) {
            button("chevron.up", -1, "Previous passage (Command-Up)")
            button("chevron.down", 1, "Next passage (Command-Down)")
        }
    }
    private func button(_ icon: String, _ d: Int, _ help: String) -> some View {
        Button { model.step(d) } label: {
            Image(systemName: icon).font(.system(size: 13 * look.scale, weight: .semibold)).foregroundStyle(look.ink)
                .frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

struct SearchRoom: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared

    /// the chosen result, or the first one when the filters have hidden the chosen one
    var hit: Hit? { model.shownResults.first { $0.id == model.selectedHit } ?? model.shownResults.first }

    var body: some View {
        VStack(spacing: 0) {
            if lib.hasSources {
                SearchBar(model: model)
                Rule()
            }
            Group {
                if !lib.hasSources {
                    ContentUnavailableView {
                        Label("No library yet", systemImage: "books.vertical")
                    } description: {
                        Text("Add your Zotero library, a folder of PDFs or your notes in Settings.")
                    } actions: {
                        Button("Open Settings") { AppController.shared?.showSettings() }
                        Button("Try the Sample Library") { SampleLibrary.install(lib: lib) }
                            .help("Made-up forensic psychology papers with notes, drafts and a reading plan, to learn Passage before adding your own")
                    }
                } else if !model.searched {
                    ContentUnavailableView {
                        Label("Find a passage", systemImage: "text.magnifyingglass")
                    } description: {
                        Text("Describe what you remember in your own words, for example\n\u{201C}juries trust confident eyewitnesses too much\u{201D}.\nEverything is searched on this Mac only.")
                    }
                } else if let hit {
                    PaneSplit(key: "search", fraction: 0.574, minLeading: 380, minTrailing: 400) {
                        PaperPane(lib: lib, hit: hit)
                    } trailing: {
                        QuotePane(lib: lib, model: model, hit: hit)
                    }
                } else {
                    ContentUnavailableView.search(text: model.query)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Search")
        // the choice follows the filters, so Copy and the arrows act on the passage that is shown
        .onChange(of: model.filter) { _, _ in follow() }
        .onChange(of: model.fromYear) { _, _ in follow() }
        .onChange(of: model.toYear) { _, _ in follow() }
        .onChange(of: model.results.map(\.id)) { _, _ in follow() }
    }

    private func follow() {
        if let h = hit, h.id != model.selectedHit { model.selectedHit = h.id }
    }
}

/// Highlights in the same room: the page on the left, the highlight and the list of all highlights on the right.
struct HighlightRoom: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared

    var body: some View {
        PaneSplit(key: "highlights", fraction: 0.55, minLeading: 380, minTrailing: 400) {
            if let h = model.currentHit {
                PaperPane(lib: lib, hit: h)
            } else {
                ContentUnavailableView("Select a highlight", systemImage: "highlighter",
                                       description: Text("It opens here on its page, with the citation ready to copy."))
            }
        } trailing: {
            VStack(spacing: 0) {
                if let h = model.currentHit {
                    // as tall as the highlight needs, and scrolling when it is longer than the room above the list
                    ScrollView {
                        QuoteBlock(lib: lib, model: model, hit: h).padding(.leading, 30).padding(.trailing, 44).padding(.top, 28).padding(.bottom, 18)
                    }
                    .frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
                    Rule()
                    HStack {
                        Text("\(lib.annotations.count) highlights").font(look.ui(13.5, .semibold)).foregroundStyle(look.ink).monospacedDigit()
                        Spacer()
                        StepButtons(model: model)
                    }
                    .padding(.leading, 30).padding(.trailing, 20).padding(.vertical, 6)
                } else {
                    PaneHeader(title: "Highlights", subtitle: "\(lib.annotations.count) highlights and comments") {}
                }
                HighlightList(lib: lib, model: model)
            }
        }
    }
}

/// Title of a list pane ("Papers", "26 documents"), where the window title used to be.
struct PaneHeader<Accessory: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var accessory: () -> Accessory
    @ObservedObject var look = Appearance.shared
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(look.title(22, .medium)).foregroundStyle(look.ink).lineLimit(1)
            if !subtitle.isEmpty { Text(subtitle).font(look.ui(12.5)).foregroundStyle(look.muted).lineLimit(1).monospacedDigit() }
            Spacer(minLength: 4)
            accessory()
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.top, 18).padding(.bottom, 8)
    }
}
