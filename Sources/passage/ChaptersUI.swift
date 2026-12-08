import SwiftUI
import AppKit

/// Chapters of the thesis and the highlights filed under them, kept in chapters.json next to the index.
final class Chapters: ObservableObject {
    static let shared = Chapters()
    @Published var book = ChapterBook() { didSet { save() } }
    /// "all", "unfiled", or a chapter id
    @Published var selected = "all"
    private var url: URL { Library.shared.supportDir.appendingPathComponent("chapters.json") }

    private init() {
        if let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(ChapterBook.self, from: d) { book = b }
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(book) else { return }
        try? d.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func shown(_ all: [Hit]) -> [Hit] {
        switch selected {
        case "all": return all
        case "unfiled": return all.filter { book.chapter(of: $0) == nil }
        default: return book.hits(in: selected, from: all)
        }
    }

    func newChapter() {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = "New chapter"
        a.informativeText = "Name the chapter or section of your thesis the highlights belong to."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.placeholderString = "e.g. 2. Eyewitness memory"
        a.accessoryView = f
        a.addButton(withTitle: "Add"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn, let c = book.add(f.stringValue) { selected = c.id }
    }

    /// The chapter's highlights as Markdown with citations in the current style, on the clipboard.
    func copyChapter(_ id: String, lib: Library) -> String {
        guard let c = book.chapters.first(where: { $0.id == id }) else { return "" }
        let hits = book.hits(in: id, from: lib.annotations)
        let md = book.markdown(chapter: c, hits: hits) { lib.citation($0, format: lib.format == "apa" ? "pandoc" : lib.format) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        return "\(hits.count) highlights copied for \(c.name)"
    }
}

/// The bar above the highlights list: choose a chapter, add one, copy one into a draft.
struct ChapterBar: View {
    @ObservedObject var chapters = Chapters.shared
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared

    var body: some View {
        HStack(spacing: 8) {
            Picker("Chapter", selection: $chapters.selected) {
                Text("All highlights").tag("all")
                Text("Not filed yet").tag("unfiled")
                if !chapters.book.chapters.isEmpty { Divider() }
                ForEach(chapters.book.chapters) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().fixedSize()
            Button { chapters.newChapter() } label: { Label("New Chapter", systemImage: "plus") }.controlSize(.small)
            if chapters.book.chapters.contains(where: { $0.id == chapters.selected }) {
                Button { model.show(flash: chapters.copyChapter(chapters.selected, lib: lib)) } label: { Label("Copy for Draft", systemImage: "doc.on.doc") }
                    .controlSize(.small)
                    .help("Copies the chapter's highlights as quotations with Pandoc citations, ready to paste into a draft")
                Button(role: .destructive) { let id = chapters.selected; chapters.selected = "all"; chapters.book.remove(id) } label: { Image(systemName: "trash") }
                    .controlSize(.small).help("Delete this chapter (the highlights stay)")
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// The menu on a highlight: file it under a chapter.
struct FileUnderMenu: View {
    @ObservedObject var chapters = Chapters.shared
    let hit: Hit

    var body: some View {
        Menu("File Under Chapter") {
            ForEach(chapters.book.chapters) { c in
                Button { chapters.book.file(hit, under: c.id) } label: {
                    if chapters.book.chapter(of: hit) == c { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                }
            }
            if !chapters.book.chapters.isEmpty { Divider() }
            Button("New Chapter\u{2026}") { chapters.newChapter(); if let c = chapters.book.chapters.last { chapters.book.file(hit, under: c.id) } }
            if chapters.book.chapter(of: hit) != nil { Button("Remove from Chapter") { chapters.book.file(hit, under: nil) } }
        }
    }
}

/// Dashboard card: a few highlights not seen for a while, different each day.
struct RevisitCard: View {
    @ObservedObject var lib: Library
    @ObservedObject var model: MainModel
    @ObservedObject var look = Appearance.shared
    @State private var picks: [Hit] = []

    var body: some View {
        Group {
            if !picks.isEmpty {
                DashCard(title: "Worth another look", icon: "sparkles") {
                    Text("Highlights you have not seen for a while.").font(.caption).foregroundStyle(.secondary)
                    ForEach(picks, id: \.chunkID) { h in
                        DashRow(action: { model.selectedHit = h.id; model.section = .highlights }) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.text).font(look.reading(13.5)).lineLimit(3).multilineTextAlignment(.leading)
                                Text(lib.citation(h)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .onAppear { choose() }
        .onChange(of: lib.annotations.count) { _, _ in choose() }
    }

    func choose() {
        let d = UserDefaults.standard
        let day = PassageLink.dayString(Date())
        let all = lib.annotations.filter { !$0.citekey.hasPrefix("note:") }
        var byKey: [String: Hit] = [:]
        for h in all { byKey[HitKey.stable(h)] = h }
        var keys: [String]
        if d.string(forKey: "resurface.day") == day, let k = d.stringArray(forKey: "resurface.keys") { keys = k }
        else {
            var seen = d.dictionary(forKey: "resurface.seen") as? [String: String] ?? [:]
            keys = Resurface.pick(keys: Array(byKey.keys), seen: seen, day: day, count: 3)
            for k in keys { seen[k] = day }
            d.set(seen, forKey: "resurface.seen"); d.set(day, forKey: "resurface.day"); d.set(keys, forKey: "resurface.keys")
        }
        picks = keys.compactMap { byKey[$0] }
    }
}
