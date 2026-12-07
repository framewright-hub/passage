import SwiftUI

// Ask Your Library and the AI helper's settings on the iPad. The answer cites numbered passages from the library;
// a source opens on its PDF page.

/// Asks the student once per provider before passages go to a company (MobileAssistant.withConsent).
struct AIConsent: ViewModifier {
    @ObservedObject var assistant: MobileAssistant
    func body(content: Content) -> some View {
        content.alert(assistant.consentFor?.consentTitle ?? "Send passages?",
                      isPresented: Binding(get: { assistant.consentFor != nil }, set: { if !$0 && assistant.consentFor != nil { assistant.answerConsent(false) } })) {
            Button("Allow") { assistant.answerConsent(true) }
            Button("Don't Allow", role: .cancel) { assistant.answerConsent(false) }
        } message: {
            Text(assistant.consentFor.map(MobileAssistant.consentText) ?? "")
        }
    }
}

struct AskList: View {
    @EnvironmentObject var assistant: MobileAssistant
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var question = Box("")
    @StateObject private var deleting = Box<AskRecord?>(nil)

    var body: some View {
        List {
            SwiftUI.Section {
                if assistant.isOn {
                    TextField("Ask a question about your reading", text: $question.value, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit(send)
                    HStack {
                        Text("With \(assistant.provider.label)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if assistant.busy { ProgressView() }
                        Button("Ask", action: send).buttonStyle(DeskButtonStyle(fill: look.accent, text: look.onAccent))
                            .disabled(assistant.busy || question.value.trimmingCharacters(in: .whitespaces).count < 3)
                    }
                    if !assistant.status.isEmpty {
                        Text(assistant.status).font(.footnote).foregroundStyle(assistant.statusOK == false ? Color.orange : .secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The AI helper is off").font(.headline)
                        Text("Turn it on to ask questions about your reading. It answers only from passages in your library and cites each one. Apple Intelligence runs on this iPad; with an API key the question and the matching passages go to the provider you choose.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Open AI Helper Settings") { model.open(.settings); model.settingsPage = .ai; model.compactColumn = .detail }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Passage sends only the question and the passages that search found for it, and the answer must cite them. Check every claim against its source.")
            }
            // the card colour of the style, not the system's grey list row (Study Desk)
            .listRowBackground(look.card(scheme))

            if !assistant.history.isEmpty {
                SwiftUI.Section("Earlier questions") {
                    ForEach(assistant.history) { r in row(r) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(look.content(scheme))
        .navigationTitle("Ask Your Library")
        .modifier(AIConsent(assistant: assistant))
        .alert("Delete this answer?", isPresented: Binding(get: { deleting.value != nil }, set: { if !$0 { deleting.value = nil } })) {
            Button("Delete", role: .destructive) { if let r = deleting.value { assistant.delete(r.id) }; deleting.value = nil }
            Button("Cancel", role: .cancel) { deleting.value = nil }
        }
    }

    private func send() {
        let q = question.value
        guard q.trimmingCharacters(in: .whitespaces).count >= 3 else { return }
        assistant.ask(q, library: library)
        question.value = ""
        model.compactColumn = .detail
    }

    private func row(_ r: AskRecord) -> some View {
        Button { assistant.selected = r.id; model.compactColumn = .detail } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.question).font(look.ui(15, .semibold)).lineLimit(2)
                Text(r.date.formatted(date: .abbreviated, time: .shortened) + " \u{00B7} " + r.provider).font(look.ui(12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, look.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .deskRow(assistant.selected == r.id, look, scheme)
        .swipeActions { Button("Delete", role: .destructive) { deleting.value = r }.tint(.red) }
        .contextMenu { Button("Delete\u{2026}", role: .destructive) { deleting.value = r } }
    }
}

struct AskSourceItem: Identifiable { let source: AskSource; var id: Int { source.n } }

struct AskDetail: View {
    @EnvironmentObject var assistant: MobileAssistant
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    @StateObject private var open = Box<AskSourceItem?>(nil)

    var body: some View {
        if let r = assistant.history.first(where: { $0.id == assistant.selected }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(r.question).font(look.ui(20, .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(r.answer)
                        .font(look.reading(17))
                        .foregroundStyle(look.readingText(scheme))
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.readingBG(scheme)))
                    let cited = AIPrompts.cited(in: r.answer)
                    Text("Sources").font(.headline)
                    ForEach(r.sources, id: \.n) { s in
                        Button { open.value = AskSourceItem(source: s) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text("[\(s.n)]").font(.callout.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(cited.contains(s.n) ? look.accent : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.citation).font(.callout.weight(.semibold))
                                    Text(s.text).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.card(scheme)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(cited.contains(s.n) ? "Cited in the answer. Opens the passage on its page." : "Not cited in the answer. Opens the passage on its page.")
                    }
                    Text("\(r.provider) \u{00B7} \(r.date.formatted(date: .abbreviated, time: .shortened)). The answer may be wrong; check it against the sources.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle(r.question)
            .inlineTitle()
            .sheet(item: $open.value) { item in AskSourceSheet(source: item.source) { open.value = nil } }
        } else {
            Text(assistant.isOn ? "Ask a question, or choose an earlier one." : "The AI helper is off.")
                .foregroundStyle(look.muted(scheme)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A source of an answer on its page, marked as in search.
struct AskSourceSheet: View {
    let source: AskSource
    var done: () -> Void
    @EnvironmentObject var look: MobileAppearance

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(source.citation).font(.headline)
                if FileManager.default.fileExists(atPath: source.path), source.path.lowercased().hasSuffix(".pdf") {
                    PDFPageView(url: URL(fileURLWithPath: source.path), pageIndex: source.pageIndex, passage: source.text)
                        .readingSurface(look.effectiveSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                } else {
                    ScrollView { Text(source.text).font(look.reading(17)).textSelection(.enabled) }
                }
            }
            .padding(16)
            .navigationTitle(source.title)
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
    }
}

/// Settings, AI Helper: Off, Apple Intelligence on this iPad, or an API key.
struct AIHelperPage: View {
    @EnvironmentObject var assistant: MobileAssistant
    @StateObject private var keyText = Box("")

    private var apiProviders: [AIProvider] { AIProvider.list(.apiKey) }

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                Text("The helper answers questions from your library and fills the literature matrix. It sees only the passages that search found and must cite them. Your papers stay on this iPad.")
                    .font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)], spacing: 10) {
                    ChoiceCard(icon: "power", title: "Off", subtitle: "Passage sends nothing anywhere.",
                               selected: assistant.provider == .off) { assistant.provider = .off }
                    ChoiceCard(icon: AIMethod.onMac.icon == "laptopcomputer" ? "ipad" : AIMethod.onMac.icon, title: "Apple Intelligence",
                               subtitle: AIMethod.onMac.subtitle, selected: assistant.provider == .apple) { assistant.provider = .apple }
                    ChoiceCard(icon: AIMethod.apiKey.icon, title: AIMethod.apiKey.title, subtitle: AIMethod.apiKey.subtitle,
                               selected: assistant.provider.method == .apiKey) {
                        if assistant.provider.method != .apiKey { assistant.provider = .openrouter }
                    }
                }
            } header: { Text("How the helper works") }

            if assistant.provider == .apple {
                SettingsGroup {
                    let st = AIClient.appleStatus()
                    Label(st.message, systemImage: st.ok ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(st.ok ? Color.primary : Color.orange)
                    Text(AIProvider.apple.note).font(.caption).foregroundStyle(.secondary)
                } header: { Text("Apple Intelligence") }
            }

            if assistant.provider.method == .apiKey {
                SettingsGroup {
                    Picker("Provider", selection: Binding(get: { assistant.provider }, set: { assistant.provider = $0; keyText.value = "" })) {
                        ForEach(apiProviders) { Text($0.label).tag($0) }
                    }
                    if !assistant.provider.note.isEmpty {
                        Text(assistant.provider.note).font(.caption).foregroundStyle(.secondary)
                    }
                    if assistant.provider == .custom {
                        TextField("Server address, like https://example.edu/v1", text: $assistant.customURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        if let problem = AIClient.addressProblem(assistant.customURL), !assistant.customURL.isEmpty {
                            Text(problem).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    HStack {
                        SecureField(assistant.hasKey(assistant.provider) ? "Key saved. Paste a new one to replace it" : "Paste your API key",
                                    text: $keyText.value)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save") { assistant.setKey(assistant.provider, keyText.value); keyText.value = "" }
                            .disabled(keyText.value.trimmingCharacters(in: .whitespaces).isEmpty)
                        if assistant.hasKey(assistant.provider) {
                            Button("Remove", role: .destructive) { assistant.setKey(assistant.provider, "") }
                        }
                    }
                    if let url = assistant.provider.getURL {
                        Link("Get a key from \(assistant.provider.label)", destination: url).font(.footnote)
                    }
                    Text("The key is kept in this iPad's Keychain and sent only to \(assistant.provider.company ?? assistant.provider.label). Use of the provider may cost money; its prices apply.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("API key") }
            }

            if assistant.isOn {
                SettingsGroup {
                    if assistant.provider != .apple {
                        let list = assistant.available[assistant.provider] ?? []
                        if list.isEmpty {
                            TextField("Model name", text: Binding(get: { assistant.model }, set: { assistant.model = $0 }))
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Text(assistant.loadingModels ? "Reading the model list…" : "The model list could not be read; enter a model name or save a key first.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Picker("Model", selection: Binding(get: { assistant.model }, set: { assistant.model = $0 })) {
                                ForEach(list, id: \.self) { Text($0).tag($0) }
                            }
                        }
                    }
                    HStack {
                        Button("Test the Connection") { assistant.testConnection() }.disabled(assistant.busy)
                        if assistant.busy { ProgressView() }
                    }
                    if !assistant.status.isEmpty {
                        Label(assistant.status, systemImage: assistant.statusOK == true ? "checkmark.circle" : assistant.statusOK == false ? "exclamationmark.triangle" : "clock")
                            .font(.footnote)
                            .foregroundStyle(assistant.statusOK == false ? Color.orange : Color.primary)
                    }
                } header: { Text("Model and test") }
            }
        }
        .navigationTitle("AI Helper")
        .onAppear { assistant.refresh() }
        .modifier(AIConsent(assistant: assistant))
    }
}
