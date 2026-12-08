import SwiftUI
import AppKit

// MARK: - Ask your library

struct AskList: View {
    @ObservedObject var ai: Assistant
    @ObservedObject var lib: Library

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Ask a question about your reading", text: $ai.draftQuestion, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { ai.ask(ai.draftQuestion, lib: lib) }
                HStack {
                    if ai.busy { ProgressView().controlSize(.small) }
                    Text(ai.status.isEmpty ? (ai.provider == .off ? "AI is off. Turn it on in Settings." : "Answers use only passages from your library.") : ai.status)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("Ask") { ai.ask(ai.draftQuestion, lib: lib) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(ai.busy || ai.provider == .off || ai.draftQuestion.count < 3)
                }
            }
            .padding(12)
            Divider()
            List(selection: $ai.selected) {
                ForEach(ai.history) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.question).lineLimit(2)
                        Text("\(r.sources.count) passages · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(r.id)
                    .contextMenu { Button("Delete", role: .destructive) { ai.delete(r.id) } }
                }
            }
            .overlay {
                if ai.history.isEmpty {
                    ContentUnavailableView("No questions yet", systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text("Ask something like: Which studies found that confidence predicts lineup accuracy?"))
                }
            }
        }
        .navigationTitle("Ask Your Library")
    }
}

struct AskDetail: View {
    @ObservedObject var ai: Assistant
    @ObservedObject var lib: Library

    var body: some View {
        if let r = ai.history.first(where: { $0.id == ai.selected }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(r.question).font(.title3.weight(.semibold)).textSelection(.enabled)
                    Text(answerText(r)).font(Appearance.shared.reading(15.5)).lineSpacing(Appearance.shared.leading)
                        .foregroundStyle(Appearance.shared.readingText).textSelection(.enabled)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Appearance.shared.readingBG))
                    HStack {
                        Button { copy(r) } label: { Label("Copy Answer with Sources", systemImage: "doc.on.doc") }
                        Spacer()
                        Text(r.provider.components(separatedBy: " (").first ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Check every claim against its passage before you use it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text("Passages sent with the question").font(.headline)
                    ForEach(r.sources, id: \.self) { s in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(s.n)").font(.callout.monospacedDigit().weight(.semibold)).frame(width: 22, height: 22)
                                .background(Circle().fill(Appearance.shared.accent.opacity(0.15)))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.title).font(.callout.weight(.medium)).lineLimit(1)
                                Text(s.text).font(.callout).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
                                HStack {
                                    Text(s.citation).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: s.path)) }.controlSize(.small)
                                }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 760, alignment: .leading)
            }
        } else {
            ContentUnavailableView("Ask your library", systemImage: "bubble.left.and.text.bubble.right",
                                   description: Text("Passage finds the most relevant passages, sends only those to the AI you chose, and asks it to answer with numbered references to them."))
        }
    }

    /// [2] in the answer becomes [2: Smith et al., 2021, p. 4] so the source is visible inline.
    func answerText(_ r: AskRecord) -> AttributedString {
        var out = ((try? AttributedString(markdown: r.answer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(r.answer)).withoutLinks()
        for s in r.sources.reversed() {
            while let range = out.range(of: "[\(s.n)]") {
                var rep = AttributedString("[\(s.n)]")
                rep.foregroundColor = Appearance.shared.accent
                rep.font = .body.weight(.semibold)
                out.replaceSubrange(range, with: rep)
                break
            }
        }
        return out
    }

    func copy(_ r: AskRecord) {
        let refs = r.sources.map { "[\($0.n)] \($0.title), \($0.citation)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.answer + "\n\nSources\n" + refs, forType: .string)
    }
}

// MARK: - Drafts in the detail column

struct DraftDetail: View {
    @ObservedObject var drafts: Drafts
    @ObservedObject var lib: Library
    var body: some View {
        if drafts.selected != nil {
            DraftEditor(drafts: drafts, lib: lib)
        } else {
            ContentUnavailableView {
                Label("Write with your sources at hand", systemImage: "square.and.pencil")
            } description: {
                Text("Drafts are Markdown files in Documents/Passage Drafts. Citations become APA 7 in-text citations and a reference list when you export a PDF.")
            } actions: {
                Button("New Draft") { drafts.newDraft() }
            }
        }
    }
}

struct AddToDraftButton: View {
    @ObservedObject var drafts: Drafts
    let hit: Hit
    @ObservedObject var model: MainModel
    var body: some View {
        Menu {
            if drafts.items.isEmpty {
                Button("New Draft with This Quote") {
                    drafts.newDraft()
                    if let u = drafts.selected { model.show(flash: "Added to " + drafts.add(Drafts.quoteMarkdown(hit), to: u)) }
                }
            }
            Section("Quote with citation, into") {
                ForEach(drafts.items) { d in
                    Button { model.show(flash: "Added to " + drafts.add(Drafts.quoteMarkdown(hit), to: d.url)) } label: { Text(label(d)) }
                }
            }
            Section("Citation only, into") {
                ForEach(drafts.items) { d in
                    Button { model.show(flash: "Added to " + drafts.add(Drafts.citeMarkdown(hit), to: d.url)) } label: { Text(label(d)) }
                }
            }
        } label: { Label("Add to Draft", systemImage: "text.append") }
        .fixedSize()
        .help("Choose the draft. In the open draft the text goes in at the cursor, in another draft at its end.")
        .onAppear { drafts.refresh() }
    }

    private func label(_ d: Drafts.Item) -> String { (d.url == drafts.selected ? "\u{2713} " : "") + d.title }
}

// MARK: - Settings

struct AISettingsSection: View {
    @ObservedObject var ai: Assistant
    @State private var key = ""
    @State private var customModel = false

    var method: AIMethod? { ai.provider.method }

    var body: some View {
        SwiftUI.Section("In use now") { summary }
        SwiftUI.Section("How it runs") {
            Text("Optional. The helper answers questions from your own passages and fills the literature matrix. Choose how it runs:")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(AIMethod.allCases.filter { !AIProvider.list($0).isEmpty }) { m in methodCard(m) }
            }
            if let method {
                providerPicker(method)
                details
            } else {
                Text("Off. Nothing leaves this Mac.").font(.callout).foregroundStyle(.secondary)
            }
        }
        // Opening this page starts no other program and contacts no company: see Assistant.detect.
        .onAppear { ai.detect(); ai.checkPlan(ai.provider); ai.refresh() }
    }

    // MARK: what is chosen now

    private var modelText: String {
        switch ai.provider {
        case .off: return ""
        case .apple: return "Apple on-device model"
        case .claudeCode: return ai.model.isEmpty ? "Default of your plan" : ai.model.capitalized
        default: return ai.model.isEmpty ? "none chosen yet" : ai.model
        }
    }

    /// The choice as it stands: a Save button would only repeat it, because every choice below is kept as soon as it is made.
    @ViewBuilder var summary: some View {
        let p = ai.provider
        let st = ai.ready[p]
        let good = p != .off && st?.ok == true
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: p == .off ? "power.circle" : good ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(p == .off ? Color.secondary : good ? Appearance.shared.success : Color.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p == .off ? "AI helper is off" : p.label).font(.headline)
                    Text(p == .off ? "Nothing leaves this Mac." : good ? "Ready to use" : (st?.message ?? "Not checked yet. Press Test Connection."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if p != .off { Button("Turn Off") { ai.provider = .off }.controlSize(.small) }
            }
            if p != .off {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
                    GridRow { Text("Runs").foregroundStyle(.secondary); Text(p.method?.title ?? "") }
                    GridRow { Text("Model").foregroundStyle(.secondary); Text(modelText) }
                    GridRow {
                        Text("Sent out").foregroundStyle(.secondary)
                        Text(ai.recipient.map { "Questions and the passages found for them go to \($0)." } ?? "Nothing. It runs on this Mac.")
                    }
                    if p.needsKey {
                        GridRow { Text("Key").foregroundStyle(.secondary); Text(ai.hasKey(p) ? "Saved in your Keychain" : "Not saved yet") }
                    }
                }
                .font(.callout)
            }
            if !key.isEmpty {
                Label("The key you typed is not saved yet. Press Save next to it.", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Label("Saved automatically. Every choice below applies as soon as you make it.", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: method cards

    func methodCard(_ m: AIMethod) -> some View {
        let selected = method == m
        let anyReady = AIProvider.list(m).contains { ai.ready[$0]?.ok == true }
        return Button {
            if !selected {
                // pick the first provider of this way that is ready, else the first one
                ai.provider = AIProvider.list(m).first { ai.ready[$0]?.ok == true } ?? AIProvider.list(m)[0]
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: m.icon).font(.title3).foregroundStyle(selected ? Appearance.shared.accent : .secondary)
                    Spacer()
                    if anyReady { Image(systemName: "checkmark.circle.fill").foregroundStyle(Appearance.shared.success).help("Something is ready to use") }
                }
                Text(m.title).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                Text(m.subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Appearance.shared.accent.opacity(0.12) : Color.secondary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Appearance.shared.accent : Color.secondary.opacity(0.2), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func providerPicker(_ m: AIMethod) -> some View {
        HStack {
            Picker(m == .apiKey ? "Provider" : "Use", selection: $ai.provider) {
                ForEach(AIProvider.list(m)) { p in
                    Text(p.label + (ai.ready[p]?.ok == true ? "  \u{2713}" : "")).tag(p)
                }
            }
            if m == .onMac || m == .plan {
                Button { ai.detect(); ai.checkPlan(ai.provider) } label: { Image(systemName: "arrow.clockwise") }.help("Check again")
            }
            Button("Turn Off") { ai.provider = .off }
        }
    }

    // MARK: the chosen provider

    @ViewBuilder var details: some View {
        let p = ai.provider
        if let st = ai.ready[p] {
            Label(st.message, systemImage: st.ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(st.ok ? Appearance.shared.success : .orange).font(.callout)
        }
        if !p.note.isEmpty { Text(p.note).font(.caption).foregroundStyle(.secondary) }

        if p == .custom {
            TextField("Server address", text: $ai.customURL, prompt: Text("https://example.edu/v1"))
                .onSubmit { ai.loadModels(p) }
        }
        if p.needsKey {
            HStack {
                SecureField(ai.hasKey(p) ? "Key saved in Keychain" : "Paste your \(p.label) API key", text: $key)
                    .onSubmit { save(p) }
                Button("Save") { save(p) }.disabled(key.isEmpty)
                if ai.hasKey(p) { Button("Remove", role: .destructive) { ai.setKey(p, ""); ai.detect() } }
            }
        }
        modelRow(p)
        HStack(spacing: 12) {
            if let url = p.getURL, ai.ready[p]?.ok != true {
                Button(p.needsKey ? "Get a Key" : "Get \(p.label)") { NSWorkspace.shared.open(url) }
            }
            if p == .codex, ai.ready[p]?.ok != true {
                Button("Copy Sign-in Command") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString("codex login", forType: .string)
                    ai.status = "Copied \u{201C}codex login\u{201D}. Paste it in Terminal, sign in, then press the refresh button."
                    ai.statusOK = nil
                }
            }
            if p == .claudeCode, ai.ready[p]?.ok != true {
                Button("Copy Sign-in Command") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString("claude auth login", forType: .string)
                    ai.status = "Copied \u{201C}claude auth login\u{201D}. Paste it in Terminal, sign in with your Claude account in the browser, then press the refresh button."
                    ai.statusOK = nil
                }
            }
            Spacer()
            Button("Test Connection") { ai.testConnection() }.disabled(ai.busy).keyboardShortcut("t", modifiers: [.command])
            if ai.busy { ProgressView().controlSize(.small) }
        }
        if !ai.status.isEmpty {
            Label(ai.status, systemImage: ai.statusOK == true ? "checkmark.circle.fill" : ai.statusOK == false ? "xmark.octagon.fill" : "info.circle")
                .foregroundStyle(ai.statusOK == true ? Appearance.shared.success : ai.statusOK == false ? Appearance.shared.danger : .secondary)
                .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if let to = ai.recipient {
            Text("Only your question and the passages found for it go to \(to). You are asked before the first request, and Settings > Privacy shows and stops it.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Runs on this Mac: your library never leaves it.").font(.caption).foregroundStyle(.secondary)
        }
    }

    func save(_ p: AIProvider) {
        guard !key.isEmpty else { return }
        ai.setKey(p, key); key = ""; ai.detect()
    }

    /// A list to choose from wherever the provider can tell which models exist, so no name has to be typed.
    @ViewBuilder func modelRow(_ p: AIProvider) -> some View {
        let list = ai.available[p] ?? []
        switch p {
        case .apple:
            LabeledContent("Model", value: "Apple on-device model")
        case .claudeCode:
            Picker("Model", selection: Binding(get: { ai.model }, set: { ai.model = $0 })) {
                Text("Default of your plan (recommended)").tag("")
                ForEach(list, id: \.self) { Text($0.capitalized).tag($0) }
            }
        default:
            HStack {
                if list.isEmpty {
                    TextField("Model", text: Binding(get: { ai.model }, set: { ai.model = $0 }),
                              prompt: Text(p.suggestedModel.isEmpty ? "model name" : p.suggestedModel))
                } else {
                    Picker("Model", selection: Binding(get: { ai.model }, set: { ai.model = $0 })) {
                        if !list.contains(ai.model) && !ai.model.isEmpty { Text(ai.model).tag(ai.model) }
                        ForEach(list, id: \.self) { m in
                            Text(m + (m.hasSuffix(":free") || m == "openrouter/free" ? "  (free)" : "")
                                   + (p == .ollama && AIProvider.isOllamaCloud(m) ? "  (runs on ollama.com)" : "")).tag(m)
                        }
                    }
                }
                Button { if ai.ensureConsent(for: p) { ai.loadModels(p) } } label: { Image(systemName: "arrow.clockwise") }
                    .help(p.company == nil ? "Load the model list" : "Load the model list from \(p.company!) (asks first)")
                if ai.loadingModels { ProgressView().controlSize(.small) }
            }
            if list.isEmpty && p.company != nil && !ai.hasConsent(p) {
                Text("The model list comes from \(p.company!). Press the refresh button to load it; Passage asks first. Or type a model name.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if list.isEmpty && (p.method == .onMac || ai.hasKey(p) || p == .openrouter) {
                Text(p.method == .onMac ? "No models found yet. Start the app and download a model, then press the refresh button."
                                        : "The model list could not be read; type a model name instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if p == .ollama && AIProvider.isOllamaCloud(ai.model) {
                Label("This model runs on ollama.com, not on this Mac. Passage asks before sending anything.", systemImage: "cloud")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
