import SwiftUI

// Drafts on the iPad: the list in the middle column, the editor with its APA preview, Cite, Check and Export in the
// detail column. The same Markdown files, citations and check as on the Mac (spec/drafts.md).

struct DraftList: View {
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var deleting = Box<DraftText.Item?>(nil)

    var body: some View {
        List {
            SwiftUI.Section {
                ForEach(drafts.items) { d in row(d) }
            } footer: {
                if !drafts.items.isEmpty {
                    Text("Markdown files in Files, On My iPad, Passage, Drafts. They open on the Mac and in Obsidian, Zettlr or Pandoc as they are.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(look.content(scheme))
        .overlay {
            if drafts.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "square.and.pencil").font(.largeTitle).foregroundStyle(look.accent)
                    Text("No drafts yet").font(.headline)
                    Text("Write a paper here with citations from your library, check it before handing in and export it as an APA formatted PDF or Word document.")
                        .font(.callout).muted().multilineTextAlignment(.center)
                    Button("New Draft") { open(new: true) }.buttonStyle(DeskButtonStyle(fill: look.accent, text: look.onAccent))
                }
                .padding(30)
            }
        }
        .navigationTitle("Drafts")
        .toolbar {
            Button { open(new: true) } label: { Label("New Draft", systemImage: "square.and.pencil") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        .onAppear { drafts.refresh() }
        .alert("Delete this draft?", isPresented: Binding(get: { deleting.value != nil }, set: { if !$0 { deleting.value = nil } })) {
            Button("Delete", role: .destructive) { if let d = deleting.value { drafts.delete(d.url) }; deleting.value = nil }
            Button("Cancel", role: .cancel) { deleting.value = nil }
        } message: {
            Text("\u{201C}\(deleting.value?.title ?? "")\u{201D} is removed from this iPad. It cannot be brought back.")
        }
    }

    private func open(new: Bool) {
        if new { drafts.newDraft() }
        model.compactColumn = .detail
    }

    private func row(_ d: DraftText.Item) -> some View {
        Button { drafts.selected = d.url; model.compactColumn = .detail } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(d.title).font(look.ui(15, .semibold)).lineLimit(2)
                Text(d.modified.formatted(date: .abbreviated, time: .shortened)).font(look.ui(13)).muted()
            }
            .padding(.vertical, look.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .deskRow(drafts.selected == d.url, look, scheme)
        .accessibilityAddTraits(drafts.selected == d.url ? .isSelected : [])
        .contextMenu { Button("Delete\u{2026}", role: .destructive) { deleting.value = d } }
        .swipeActions { Button("Delete", role: .destructive) { deleting.value = d }.tint(.red) }
    }
}

struct ShareFile: Identifiable { let url: URL; var id: URL { url } }

struct DraftEditor: View {
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var preview = Box(false)
    @StateObject private var showCite = Box(false)
    @StateObject private var showCheck = Box(false)
    @StateObject private var share = Box<ShareFile?>(nil)
    @StateObject private var exportFailed = Box(false)

    var body: some View {
        VStack(spacing: 0) {
            // labels when there is room, icons only in a narrow column
            ViewThatFits(in: .horizontal) {
                toolbar(.titleAndIcon)
                toolbar(.iconOnly)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
            if preview.value {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(drafts.pages.enumerated()), id: \.offset) { i, page in
                            Image(decorative: page, scale: 2)
                                .resizable().aspectRatio(contentMode: .fit)
                                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                                .accessibilityLabel("Page \(i + 1) of \(drafts.pages.count)")
                        }
                    }
                    .padding(16)
                }
                .background(Color.secondary.opacity(0.12))
            } else {
                DraftTextView(drafts: drafts, fontSize: CGFloat(15 * look.scale),
                              background: PlatformColor(look.readingBG(scheme)), foreground: PlatformColor(look.readingText(scheme)))
            }
            Divider()
            // the warning and the goal share a line where both fit; in a narrow window the warning takes its own
            // line, so it is read in full and not cut to "Not in your..."
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { problems; Spacer(); GoalView() }
                VStack(alignment: .leading, spacing: 4) {
                    problems.lineLimit(3)
                    HStack { Spacer(); GoalView() }
                }
            }
            .font(.footnote)
            .padding(.horizontal, 14).padding(.vertical, 6)
        }
        .navigationTitle(Manuscript.parse(drafts.text).meta["title"] ?? drafts.selected?.deletingPathExtension().lastPathComponent ?? "Draft")
        .inlineTitle()
        .sheet(isPresented: $showCite.value) { CitePicker { showCite.value = false } }
        .sheet(isPresented: $showCheck.value) {
            CheckSheet { item in
                showCheck.value = false
                if let a = item.anchor { preview.value = false; drafts.reveal(a) }
            }
        }
        .sheet(item: $share.value) { f in ActivityView(url: f.url) }
        .alert("The export did not work", isPresented: $exportFailed.value) { Button("OK") {} }
        .onAppear { drafts.previewOpen = preview.value }
        // here and not on the picker: the toolbar sits in a ViewThatFits, where onChange did not fire
        .onChange(of: preview.value) { _, on in drafts.previewOpen = on }
    }

    @ViewBuilder private var problems: some View {
        if !drafts.problems.isEmpty {
            Label("Not in your library: \(drafts.problems.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func toolbar<S: LabelStyle>(_ style: S) -> some View {
        HStack(spacing: 8) {
            Picker("View", selection: $preview.value) {
                Text("Write").tag(false)
                Text("Preview").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
            if !preview.value { insertMenu.fixedSize() }
            Button { showCite.value = true } label: { Label("Cite", systemImage: "quote.bubble") }
                .keyboardShortcut("k", modifiers: [.command, .shift]).fixedSize()
            Button { drafts.check(); showCheck.value = true } label: { Label("Check", systemImage: "checklist") }.fixedSize()
            Spacer(minLength: 0)
            Menu {
                Button("PDF (APA 7)") { export(drafts.exportPDF()) }
                Button("Word (.docx)") { export(drafts.exportWord()) }
                Button("LaTeX for Overleaf (.zip)") { export(drafts.exportLaTeX()) }
                Button("Markdown") { export(drafts.exportMarkdown()) }
            } label: { Label("Export", systemImage: "square.and.arrow.up") }
            .fixedSize()
        }
        .labelStyle(style)
        .buttonStyle(.bordered)
        .font(.callout)
    }

    private func export(_ url: URL?) {
        if let url { share.value = ShareFile(url: url) } else { exportFailed.value = true }
    }

    /// Everything a paper is made of, so nobody has to remember the Markdown for it.
    private var insertMenu: some View {
        Menu {
            SwiftUI.Section("Paper details") {
                Button("Title") { drafts.insertField("title", "Title of the Paper") }
                Button("Author") { drafts.insertField("author", "Your Name") }
                Button("Affiliation") { drafts.insertField("affiliation", "Department, University") }
                Button("Course") { drafts.insertField("course", "Course Number: Course Name") }
                Button("Instructor") { drafts.insertField("instructor", "Dr. Instructor Name") }
                Button("Date") { drafts.insertField("date", Date().formatted(date: .long, time: .omitted)) }
                Button("Word Goal") { drafts.insertField("target", "2500") }
                Button("Deadline") {
                    drafts.insertField("deadline", DraftText.isoDate(Calendar.current.date(byAdding: .day, value: 14, to: Date())!))
                }
            }
            SwiftUI.Section("Structure") {
                Button("Heading") { drafts.insertMarkup("\n\n# ", "\n\n", "Heading") }
                Button("Subheading") { drafts.insertMarkup("\n\n## ", "\n\n", "Subheading") }
                Button("Small Heading") { drafts.insertMarkup("\n\n### ", "\n\n", "Small heading") }
                Button("Block Quote") { drafts.insertMarkup("\n\n> ", "\n\n", "Quoted text") }
                Button("Bulleted List") { drafts.insertMarkup("\n\n- ", "\n- Second item\n\n", "First item") }
                Button("Numbered List") { drafts.insertMarkup("\n\n1. ", "\n2. Second item\n\n", "First item") }
                Button("Page Break") { drafts.insert("\n\n\\newpage\n\n") }
            }
            SwiftUI.Section("Text") {
                Button("Bold") { drafts.insertMarkup("**", "**", "bold text") }
                Button("Italic") { drafts.insertMarkup("*", "*", "italic text") }
            }
        } label: { Label("Insert", systemImage: "plus.square") }
    }
}

/// Words against the goal and days to the deadline, from the draft's paper details.
struct GoalView: View {
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 8) {
            if let t = drafts.target, t > 0 {
                ProgressView(value: Double(min(drafts.wordCount, t)), total: Double(t)).frame(width: 70)
                Text("\(drafts.wordCount.formatted()) / \(t.formatted()) words").monospacedDigit().fixedSize()
            } else {
                Text("\(drafts.wordCount.formatted()) words").monospacedDigit()
            }
            if let d = drafts.daysLeft {
                Text(DraftText.dueText(d)).fixedSize().foregroundStyle(d <= 3 ? look.danger(scheme) : look.muted(scheme))
                    .fontWeight(d < 0 ? .semibold : nil)
            }
        }
        .muted()
        .accessibilityElement(children: .combine)
    }
}

/// Search the library and insert a citation or a quote with its citation at the cursor.
struct CitePicker: View {
    var done: () -> Void
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var drafts: MobileDrafts
    @StateObject private var query = Box("")
    @StateObject private var hits = Box<[Hit]>([])
    @StateObject private var searching = Box(false)

    var body: some View {
        NavigationStack {
            List {
                if hits.value.isEmpty {
                    Text(query.value.count < 3 ? "Describe the passage you want to cite in a few words." : "No passages found.")
                        .muted()
                }
                ForEach(hits.value, id: \.chunkID) { h in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(h.text).lineLimit(4).font(.callout)
                        HStack {
                            Text(MobileLibrary.citation(h)).font(.caption.monospaced()).muted()
                            Spacer()
                            Button("Cite") { insert(DraftText.cite(h)) }
                            Button("Quote") { insert(DraftText.quote(h)) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            }
            .searchable(text: $query.value, isPresented: $searching.value, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Describe the passage")
            // the field takes the keyboard as soon as the sheet is up, so typing starts the search
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { searching.value = true } }
            .task(id: query.value) {
                let q = query.value
                guard q.count >= 3 else { hits.value = []; return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                let r = await library.search(q, filter: "papers") ?? []
                if q == query.value { hits.value = Array(r.prefix(12)) }
            }
            .navigationTitle("Cite")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done() } } }
        }
    }

    private func insert(_ s: String) {
        done()
        // the sheet is still closing; the text view takes the cursor back after it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { drafts.insert(s) }
    }
}

/// The hand-in check: citations, references and quotes against the PDFs. A finding with a place in the draft
/// takes the writer there.
struct CheckSheet: View {
    var onSelect: (CheckItem) -> Void
    @EnvironmentObject var drafts: MobileDrafts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if drafts.checking {
                    ProgressView("Checking citations and quotes").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        SwiftUI.Section {
                            ForEach(drafts.checkItems) { i in row(i) }
                        } header: {
                            let e = drafts.checkItems.filter { $0.level == .error }.count
                            let w = drafts.checkItems.filter { $0.level == .warning }.count
                            Text("\(e) to fix · \(w) to review")
                        } footer: {
                            Text("Passage compares quotes with the text of your PDFs. It does not judge whether a source supports your claim.")
                        }
                    }
                }
            }
            .navigationTitle("Check before handing in")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func row(_ i: CheckItem) -> some View {
        let content = HStack(alignment: .top, spacing: 10) {
            Image(systemName: i.level == .ok ? "checkmark.circle.fill" : i.level == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                .foregroundStyle(i.level == .ok ? .green : i.level == .warning ? .orange : .red)
                .accessibilityLabel(i.level == .ok ? "Fine" : i.level == .warning ? "To review" : "To fix")
            VStack(alignment: .leading, spacing: 3) {
                Text(i.title).font(.callout.weight(.semibold))
                Text(i.detail).font(.footnote).muted().fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if i.anchor != nil { Image(systemName: "arrow.right.circle").muted().accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        if i.anchor != nil {
            Button { onSelect(i) } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint("Shows this place in the draft")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}
