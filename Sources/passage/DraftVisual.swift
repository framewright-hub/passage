import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Front matter and blocks

extension Manuscript {
    /// Front matter as ordered pairs, so editing one field keeps the others and their order.
    static func split(_ text: String) -> (pairs: [(key: String, value: String)], body: String, has: Bool) {
        guard text.hasPrefix("---"),
              let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return ([], text, false) }
        var pairs: [(key: String, value: String)] = []
        for line in text[text.index(text.startIndex, offsetBy: 3)..<end.lowerBound].split(separator: "\n") {
            guard let c = line.firstIndex(of: ":") else { continue }
            let k = line[..<c].trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { pairs.append((k, v)) }
        }
        return (pairs, String(text[end.upperBound...]), true)
    }

    /// `body` starts with its own line break, as `split` returns it.
    static func join(_ pairs: [(key: String, value: String)], body: String) -> String {
        if pairs.isEmpty { return body.trimmingCharacters(in: .newlines).isEmpty ? "" : String(body.drop { $0 == "\n" }) }
        return "---\n" + pairs.map { "\($0.key): \($0.value)" }.joined(separator: "\n") + "\n---" + body
    }

    /// Sets, adds or (with nil or an empty value) removes one front matter field.
    static func setMeta(_ text: String, _ key: String, _ value: String?) -> String {
        let s = split(text)
        var pairs = s.pairs
        let v = value?.trimmingCharacters(in: .whitespaces) ?? ""
        if let i = pairs.firstIndex(where: { $0.key.lowercased() == key }) {
            if v.isEmpty { pairs.remove(at: i) } else { pairs[i].value = v }
        } else if !v.isEmpty {
            // keep the usual order: title, author, affiliation, course, instructor, date, target, deadline
            let order = fieldOrder
            let rank = order.firstIndex(of: key) ?? order.count
            let at = pairs.firstIndex { (order.firstIndex(of: $0.key.lowercased()) ?? order.count) > rank } ?? pairs.count
            pairs.insert((key, v), at: at)
        }
        return join(pairs, body: s.has ? s.body : "\n\n" + text)
    }

    static let fieldOrder = ["title", "author", "affiliation", "course", "instructor", "date", "target", "deadline"]

    static func blocks(_ body: String) -> [DraftBlock] {
        var out: [DraftBlock] = []
        var buf: [String] = []
        var kind: DraftBlock.Kind?
        func flush() {
            if let k = kind, !buf.isEmpty { out.append(DraftBlock(kind: k, text: buf.joined(separator: "\n"))) }
            buf = []; kind = nil
        }
        for raw in body.components(separatedBy: .newlines) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            if t.hasPrefix("#") {
                flush()
                let level = t.prefix { $0 == "#" }.count
                out.append(DraftBlock(kind: level == 1 ? .h1 : level == 2 ? .h2 : .h3, text: t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                continue
            }
            if t == "\\newpage" || t == "<!-- pagebreak -->" { flush(); out.append(DraftBlock(kind: .pageBreak, text: "")); continue }
            if t.range(of: #"^([-*+]|\d+\.)\s+"#, options: .regularExpression) != nil {
                let k: DraftBlock.Kind = t.first!.isNumber ? .numbers : .bullets
                if kind != .bullets && kind != .numbers { flush(); kind = k }
                buf.append(t.replacingOccurrences(of: #"^([-*+]|\d+\.)\s+"#, with: "", options: .regularExpression))
                continue
            }
            if kind == nil || kind == .bullets || kind == .numbers { flush(); kind = t.hasPrefix(">") ? .quote : .paragraph }
            buf.append(kind == .quote ? t.replacingOccurrences(of: #"^>\s?"#, with: "", options: .regularExpression) : t)
        }
        flush()
        return out
    }

    static func markdown(_ blocks: [DraftBlock]) -> String {
        blocks.map { b -> String in
            let lines = b.text.components(separatedBy: "\n")
            let one = lines.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            switch b.kind {
            case .h1: return "# " + one
            case .h2: return "## " + one
            case .h3: return "### " + one
            case .paragraph: return b.text
            case .quote: return lines.map { "> " + $0 }.joined(separator: "\n")
            case .bullets: return lines.map { "- " + $0 }.joined(separator: "\n")
            case .numbers: return lines.enumerated().map { "\($0.offset + 1). " + $0.element }.joined(separator: "\n")
            case .pageBreak: return "\\newpage"
            }
        }.joined(separator: "\n\n") + "\n"
    }
}

struct DraftBlock: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case h1, h2, h3, paragraph, quote, bullets, numbers, pageBreak
        var name: String {
            switch self {
            case .h1: return "Heading"
            case .h2: return "Subheading"
            case .h3: return "Small heading"
            case .paragraph: return "Paragraph"
            case .quote: return "Block quote"
            case .bullets: return "Bulleted list"
            case .numbers: return "Numbered list"
            case .pageBreak: return "Page break"
            }
        }
        var icon: String {
            switch self {
            case .h1: return "textformat.size.larger"
            case .h2: return "textformat.size"
            case .h3: return "textformat.size.smaller"
            case .paragraph: return "text.alignleft"
            case .quote: return "text.quote"
            case .bullets: return "list.bullet"
            case .numbers: return "list.number"
            case .pageBreak: return "rectangle.split.1x2"
            }
        }
        var placeholder: String {
            switch self {
            case .h1, .h2, .h3: return name
            case .paragraph: return "Write here"
            case .quote: return "Quoted text"
            case .bullets, .numbers: return "One item per line"
            case .pageBreak: return ""
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var text: String
}

/// The draft as paper details and blocks. The Markdown file stays the only copy: every change is written back to it.
final class VisualDraft: ObservableObject {
    @Published var pairs: [(key: String, value: String)] = []
    @Published var blocks: [DraftBlock] = []
    @Published var active: UUID?
    @Published var dragging: UUID?
    /// The block a Check finding pointed to: marked for a moment.
    @Published var flash: UUID?
    struct Jump: Equatable { var id: UUID; var n: Int }
    @Published var jump: Jump?
    private var revealLast: (anchor: String, block: Int)?
    var newKind: DraftBlock.Kind?
    private(set) var last = ""
    weak var drafts: Drafts?

    func load(_ text: String) {
        let s = Manuscript.split(text)
        pairs = s.pairs
        blocks = Manuscript.blocks(s.body)
        last = text
    }

    func commit() {
        let s = Manuscript.join(pairs, body: "\n\n" + Manuscript.markdown(blocks))
        last = s
        drafts?.text = s
    }

    func meta(_ key: String) -> String {
        pairs.first { $0.key.lowercased() == key }?.value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) ?? ""
    }

    func setMeta(_ key: String, _ value: String) {
        if let i = pairs.firstIndex(where: { $0.key.lowercased() == key }) {
            if value.isEmpty { pairs.remove(at: i) } else { pairs[i].value = value }
        } else if !value.isEmpty {
            let order = Manuscript.fieldOrder
            let rank = order.firstIndex(of: key) ?? order.count
            let at = pairs.firstIndex { (order.firstIndex(of: $0.key.lowercased()) ?? order.count) > rank } ?? pairs.count
            pairs.insert((key, value), at: at)
        }
        commit()
    }

    func index(_ id: UUID?) -> Int? { id.flatMap { i in blocks.firstIndex { $0.id == i } } }

    func text(_ id: UUID) -> String { blocks.first { $0.id == id }?.text ?? "" }

    func setText(_ id: UUID, _ t: String) {
        guard let i = index(id), blocks[i].text != t else { return }
        blocks[i].text = t
        commit()
    }

    func setKind(_ id: UUID, _ k: DraftBlock.Kind) {
        guard let i = index(id) else { return }
        blocks[i].kind = k
        if k == .pageBreak { blocks[i].text = "" }
        commit()
    }

    /// Adds a block after the given one, or after the block being edited, or at the end.
    @discardableResult func add(_ kind: DraftBlock.Kind, after: UUID? = nil, text: String = "") -> UUID {
        let b = DraftBlock(kind: kind, text: text)
        let at = (index(after ?? active).map { $0 + 1 }) ?? blocks.count
        blocks.insert(b, at: at)
        active = b.id
        commit()
        return b.id
    }

    func delete(_ id: UUID) {
        blocks.removeAll { $0.id == id }
        if active == id { active = nil }
        commit()
    }

    func move(_ id: UUID, by d: Int) {
        guard let i = index(id), blocks.indices.contains(i + d) else { return }
        blocks.swapAt(i, i + d)
        commit()
    }

    /// While something is dragged over a block (nil = the end): a new block appears there, or the dragged one moves there.
    func dragEntered(_ target: UUID?) {
        if let k = newKind {
            let b = DraftBlock(kind: k, text: "")
            blocks.insert(b, at: index(target) ?? blocks.count)
            newKind = nil; dragging = b.id; active = b.id
            return
        }
        guard let d = dragging, d != target, let from = index(d) else { return }
        let to = index(target) ?? blocks.count - 1
        guard from != to else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            let b = blocks.remove(at: from)
            blocks.insert(b, at: min(to, blocks.count))
        }
    }

    func dropped() { dragging = nil; newKind = nil; commit() }

    /// Check panel: scrolls to the block that holds `anchor`, focuses it and marks it. Again on the same finding: the next block.
    func reveal(_ anchor: String) {
        let hits = blocks.indices.filter { !Drafts.occurrences(of: anchor, in: blocks[$0].text).isEmpty }
        guard !hits.isEmpty else { return }
        var at = hits[0]
        if let l = revealLast, l.anchor == anchor, let n = hits.first(where: { $0 > l.block }) { at = n }
        revealLast = (anchor, at)
        let id = blocks[at].id
        active = id; flash = id
        jump = Jump(id: id, n: (jump?.n ?? 0) + 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in if self?.flash == id { self?.flash = nil } }
    }

    /// A citation or quote from the Cite button: long quotes become their own block, the rest goes into the block being edited.
    func insertFromCite(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix(">") {
            add(.quote, text: t.replacingOccurrences(of: #"^>\s?"#, with: "", options: .regularExpression))
        } else if let i = index(active), blocks[i].kind != .pageBreak {
            let cur = blocks[i].text
            blocks[i].text = cur.isEmpty || cur.hasSuffix(" ") || cur.hasSuffix("\n") ? cur + t : cur + " " + t
            commit()
        } else {
            add(.paragraph, text: t)
        }
    }
}

// MARK: - Visual editor

struct VisualDraftEditor: View {
    @ObservedObject var drafts: Drafts
    @StateObject private var model = VisualDraft()
    @ObservedObject var look = Appearance.shared
    @FocusState private var focus: UUID?

    var body: some View {
        HStack(spacing: 0) {
            palette
            Divider()
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    PaperDetails(model: model)
                    ForEach(model.blocks) { b in
                        BlockRow(block: b, model: model, focus: $focus)
                            .id(b.id)
                            .opacity(model.dragging == b.id ? 0.35 : 1)
                            .onDrop(of: [.text], delegate: BlockDrop(target: b.id, model: model))
                    }
                    // the end of the paper is a drop target too
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                        Text(model.blocks.isEmpty ? "Click a block on the left to start, or drag it here." : "Drag a block here to put it at the end.")
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(.secondary.opacity(0.4)))
                    .contentShape(Rectangle())
                    .onDrop(of: [.text], delegate: BlockDrop(target: nil, model: model))
                }
                .padding(.horizontal, 24).padding(.vertical, 18)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(look.readingBG)
            .foregroundStyle(look.readingText)
            .environment(\.colorScheme, look.cardScheme ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light))
            .onChange(of: model.jump) { _, j in
                guard let j else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(j.id, anchor: .center) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focus = j.id }
            }
            }
        }
        .onAppear {
            model.drafts = drafts
            model.load(drafts.text)
            let m = model
            drafts.insertAtCursor = { [weak m] s in m?.insertFromCite(s) }
            drafts.selectInEditor = nil; drafts.wrapSelection = nil
            drafts.revealBlock = { [weak m] anchor in
                // the popover is still closing
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { m?.reveal(anchor) }
            }
        }
        .onChange(of: drafts.text) { _, t in if t != model.last { model.load(t) } }
        .onChange(of: focus) { _, f in if let f { model.active = f } }
    }

    /// Blocks to click or drag into the paper.
    private var palette: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Blocks").font(.headline)
            Text("Click to add below the block you are in, or drag into place.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
            ForEach(DraftBlock.Kind.allCases, id: \.self) { k in
                HStack(spacing: 8) {
                    Image(systemName: k.icon).frame(width: 18).foregroundStyle(look.accent)
                    Text(k.name).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.callout)
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(0.5)))
                .contentShape(Rectangle())
                .onTapGesture { focus = model.add(k) }
                .onDrag {
                    model.newKind = k; model.dragging = nil
                    return NSItemProvider(object: k.rawValue as NSString)
                }
                .help("Add a \(k.name.lowercased())")
                .accessibilityAddTraits(.isButton)
            }
            Spacer()
        }
        .padding(12)
        .frame(width: 172)
    }
}

struct BlockDrop: DropDelegate {
    let target: UUID?
    let model: VisualDraft
    func dropEntered(info: DropInfo) { model.dragEntered(target) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { model.dropped(); return true }
}

/// Title page fields and the word goal, as a form instead of `key: value` lines.
struct PaperDetails: View {
    @ObservedObject var model: VisualDraft
    @ObservedObject var look = Appearance.shared

    private static let iso: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Paper details", systemImage: "doc.text").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 7) {
                field("Title", "title", "Title of the paper")
                field("Author", "author", "Your name")
                field("Affiliation", "affiliation", "Department, University")
                field("Course", "course", "Course number: Course name")
                field("Instructor", "instructor", "Dr. Instructor Name")
                GridRow {
                    label("Date")
                    HStack {
                        input("date", "Due date as shown on the title page")
                        Button("Today") { model.setMeta("date", Date().formatted(date: .long, time: .omitted)) }.controlSize(.small)
                    }
                }
                GridRow {
                    label("Word goal")
                    HStack {
                        input("target", "For example 2500").frame(width: 130)
                        Spacer()
                    }
                }
                GridRow {
                    label("Deadline")
                    HStack {
                        if let d = Self.iso.date(from: model.meta("deadline")) {
                            DatePicker("", selection: Binding(get: { d }, set: { model.setMeta("deadline", Self.iso.string(from: $0)) }),
                                       displayedComponents: .date).labelsHidden().fixedSize()
                            Button("Remove") { model.setMeta("deadline", "") }.controlSize(.small)
                        } else {
                            Button("Set a deadline") {
                                model.setMeta("deadline", Self.iso.string(from: Calendar.current.date(byAdding: .day, value: 14, to: Date())!))
                            }.controlSize(.small)
                        }
                        Spacer()
                    }
                }
            }
            Text("These fill the APA title page. Empty fields are left out.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(look.accent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(look.accent.opacity(0.25)))
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.callout).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private func input(_ key: String, _ hint: String) -> some View {
        TextField(hint, text: Binding(get: { model.meta(key) }, set: { model.setMeta(key, $0) }))
            .textFieldStyle(.roundedBorder)
    }

    private func field(_ name: String, _ key: String, _ hint: String) -> some View {
        GridRow { label(name); input(key, hint) }
    }
}

/// One block of the paper, drawn close to how it prints: centered bold heading, indented quote, and so on.
struct BlockRow: View {
    let block: DraftBlock
    @ObservedObject var model: VisualDraft
    var focus: FocusState<UUID?>.Binding
    @ObservedObject var look = Appearance.shared

    var body: some View {
        let on = model.active == block.id
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 26)
                .contentShape(Rectangle())
                .onDrag {
                    model.dragging = block.id; model.newKind = nil
                    return NSItemProvider(object: block.id.uuidString as NSString)
                }
                .help("Drag to move this block")
                .accessibilityLabel("Move \(block.kind.name)")
            content.frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Section("Turn into") {
                    ForEach(DraftBlock.Kind.allCases, id: \.self) { k in
                        Button { model.setKind(block.id, k) } label: { Label(k.name, systemImage: k.icon) }.disabled(k == block.kind)
                    }
                }
                Button("Move Up") { model.move(block.id, by: -1) }.disabled(model.index(block.id) == 0)
                Button("Move Down") { model.move(block.id, by: 1) }.disabled(model.index(block.id) == model.blocks.count - 1)
                Divider()
                Button("Delete", role: .destructive) { model.delete(block.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 22, height: 26).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(.secondary)
            .help("\(block.kind.name): change type, move or delete")
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.flash == block.id ? Color.orange.opacity(0.22) : on ? look.accent.opacity(0.07) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.flash == block.id ? Color.orange : on ? look.accent.opacity(0.45) : Color.secondary.opacity(0.14),
                                                                lineWidth: model.flash == block.id ? 2 : 1))
        .animation(.easeOut(duration: 0.3), value: model.flash)
    }

    private var binding: Binding<String> {
        Binding(get: { model.text(block.id) }, set: { model.setText(block.id, $0) })
    }

    private func editor(_ font: Font, align: TextAlignment = .leading) -> some View {
        TextField(block.kind.placeholder, text: binding, axis: .vertical)
            .textFieldStyle(.plain)
            .font(font)
            .multilineTextAlignment(align)
            .lineSpacing(look.leading)
            .focused(focus, equals: block.id)
            .onSubmit {
                // Return in a list starts the next item; anywhere else it starts a new paragraph below
                if block.kind == .bullets || block.kind == .numbers {
                    model.setText(block.id, model.text(block.id) + "\n")
                    focus.wrappedValue = block.id
                } else {
                    focus.wrappedValue = model.add(.paragraph, after: block.id)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .h1: editor(look.reading(20).bold(), align: .center).frame(maxWidth: .infinity)
        case .h2: editor(look.reading(17).bold())
        case .h3: editor(look.reading(15.5).bold().italic())
        case .paragraph: editor(look.reading(15))
        case .quote:
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(look.accent.opacity(0.6)).frame(width: 3)
                editor(look.reading(15))
            }
            .padding(.leading, 18)
        case .bullets, .numbers:
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(Array(block.text.components(separatedBy: "\n").enumerated()), id: \.offset) { i, _ in
                        Text(block.kind == .bullets ? "\u{2022}" : "\(i + 1).").font(look.reading(15)).lineSpacing(look.leading)
                            .padding(.bottom, look.leading)
                    }
                }
                .opacity(0.75)
                editor(look.reading(15))
            }
            .padding(.leading, 10)
        case .pageBreak:
            HStack(spacing: 8) {
                VStack { Divider() }
                Text("Page break").font(.caption).foregroundStyle(.secondary)
                VStack { Divider() }
            }
            .frame(height: 26)
        }
    }
}
