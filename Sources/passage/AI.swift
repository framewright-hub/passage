import AppKit
import Foundation
import Combine

// The Mac's AI helper: settings, the permission question and Ask Your Library. Providers and the client are in
// Sources/PassageApple/AIClient.swift, shared with the iPad; the prompts and the answer format in PassageCore.

/// The AI helper. It only ever sees the passages search found for the question, and must cite them.
final class Assistant: ObservableObject {
    static let shared = Assistant()
    private let defaults = UserDefaults.standard

    @Published var provider: AIProvider { didSet { defaults.set(provider.rawValue, forKey: "ai.provider"); status = ""; refresh() } }
    @Published var models: [String: String] { didSet { defaults.set(models, forKey: "ai.models") } }
    @Published var customURL: String { didSet { defaults.set(customURL, forKey: "ai.customURL") } }
    @Published var status = ""
    @Published var statusOK: Bool?
    @Published var busy = false
    @Published var history: [AskRecord] = []
    @Published var selected: UUID?
    @Published var draftQuestion = ""
    /// What the setup screen found: readiness per provider and the models each offers.
    @Published var ready: [AIProvider: (ok: Bool, message: String)] = [:]
    @Published var available: [AIProvider: [String]] = [:]
    @Published var loadingModels = false

    var model: String {
        get { models[provider.rawValue] ?? provider.suggestedModel }
        set { models[provider.rawValue] = newValue; objectWillChange.send() }
    }
    var client: AIClient { AIClient(provider: provider, model: model, baseURL: customURL) }

    private init() {
        let saved = defaults.string(forKey: "ai.provider") ?? ""
        var p = AIProvider(rawValue: saved) ?? .off
        if !AIProvider.available.contains(p) { p = .off }
        provider = p
        models = defaults.dictionary(forKey: "ai.models") as? [String: String] ?? [:]
        customURL = defaults.string(forKey: "ai.customURL") ?? ""
        if let d = defaults.data(forKey: "ai.history"), let h = try? JSONDecoder().decode([AskRecord].self, from: d) { history = h }
    }

    func hasKey(_ p: AIProvider) -> Bool { Keychain.get(p.rawValue) != nil }
    func setKey(_ p: AIProvider, _ v: String) {
        Keychain.set(p.rawValue, v.trimmingCharacters(in: .whitespacesAndNewlines))
        objectWillChange.send()
        loadModels(p)
    }

    /// Checks what is available on this Mac: Apple Intelligence, local servers, signed-in programs, saved keys.
    func detect() {
        ready[.apple] = AIClient.appleStatus()
        for p in [AIProvider.ollama, .lmstudio] {
            Task {
                let list = await AIClient.models(for: p)
                await MainActor.run {
                    self.available[p] = list
                    self.ready[p] = list.isEmpty ? (false, p == .ollama ? "Ollama is not running or has no models yet." : "LM Studio's server is not running or no model is loaded.")
                                                 : (true, "\(list.count) model\(list.count == 1 ? "" : "s") found.")
                    self.pickDefaultModel(p)
                }
            }
        }
        #if !APPSTORE
        for p in [AIProvider.codex, .claudeCode] {
            Task {
                let s = await AIClient.planStatus(p)
                await MainActor.run { self.ready[p] = s; if s.ok && p == .codex { self.loadModels(p) } }
            }
        }
        #endif
        for p in AIProvider.list(.apiKey) where p != .custom {
            ready[p] = hasKey(p) ? (true, "Key saved in Keychain.") : (false, "No key yet.")
        }
    }

    func refresh() { if provider != .off { loadModels(provider) } }

    func loadModels(_ p: AIProvider) {
        guard p != .off, p != .apple else { return }
        loadingModels = true
        Task {
            let list = await AIClient.models(for: p, baseURL: customURL)
            await MainActor.run {
                self.available[p] = list
                self.loadingModels = false
                self.pickDefaultModel(p)
            }
        }
    }

    /// Keep the chosen model when the provider still offers it, otherwise take the suggestion or the first one.
    private func pickDefaultModel(_ p: AIProvider) {
        let list = available[p] ?? []
        guard !list.isEmpty else { return }
        if p == .claudeCode { return }   // empty means the program's own default, which is fine there
        let current = models[p.rawValue] ?? ""
        if current.isEmpty || !list.contains(current) {
            models[p.rawValue] = list.contains(p.suggestedModel) ? p.suggestedModel : list[0]
        }
    }

    /// App Store guideline 5.1.2(i): say what goes to which company and get explicit permission first.
    /// Asked once per provider; nothing is asked when the model runs on this Mac.
    func ensureConsent() -> Bool {
        guard provider != .off else { return false }
        guard provider.company != nil else { return true }
        let key = provider.consentKey("ai.consent", server: customURL)
        if UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = provider.consentTitle
        a.informativeText = provider.consentText(local: "an AI on this Mac")
        a.addButton(withTitle: "Allow")
        a.addButton(withTitle: "Don't Allow")
        NSApp.activate()
        let ok = a.runModal() == .alertFirstButtonReturn
        if ok { UserDefaults.standard.set(true, forKey: key) }
        return ok
    }

    func testConnection() {
        guard ensureConsent() else { status = "Not sent: permission was not given."; statusOK = false; return }
        busy = true; status = "Asking \(provider.label) for a short reply…"; statusOK = nil
        let c = client
        let started = Date()
        Task {
            do {
                let r = try await c.complete(system: "Reply with the single word OK.", prompt: "Connection test.")
                let secs = Date().timeIntervalSince(started)
                await MainActor.run {
                    self.status = "Working. \(self.provider.label) answered \u{201C}\(r.prefix(30))\u{201D} in \(String(format: "%.1f", secs)) s."
                    self.statusOK = true; self.busy = false
                }
            } catch {
                await MainActor.run { self.status = error.localizedDescription; self.statusOK = false; self.busy = false }
            }
        }
    }

    static var system: String { AIPrompts.ask }

    /// Searches the library, sends the question with the passages found, stores the answer.
    func ask(_ question: String, lib: Library) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, !busy else { return }
        guard ensureConsent() else { status = "Not sent: permission was not given."; return }
        busy = true; status = "Finding passages…"
        let limit = AIPrompts.askLimit(onDevice: provider == .apple)
        lib.search(q, limit: limit) { hits in
            let usable = hits.filter { !$0.text.isEmpty }
            let sources = usable.enumerated().map { i, h in
                AskSource(n: i + 1, title: h.title, citation: lib.citation(h), text: h.text, path: h.path, pageIndex: h.pageIndex)
            }
            guard !sources.isEmpty else {
                self.busy = false; self.status = "Nothing in your library matches this question."
                return
            }
            let prompt = AIPrompts.askPrompt(question: q, sources: sources)
            self.status = "Asking \(self.provider.label)…"
            let c = self.client
            let providerName = self.provider.label + (self.model.isEmpty ? "" : " \u{00B7} \(self.model)")
            let more = AskMore(first: sources) { query, limit in
                let hits = await lib.search(query, limit: limit)
                return await MainActor.run {
                    hits.filter { !$0.text.isEmpty }.map { h in
                        AskSource(n: 0, title: h.title, citation: lib.citation(h), text: h.text, path: h.path, pageIndex: h.pageIndex)
                    }
                }
            }
            Task {
                do {
                    let answer = c.provider == .apple
                        ? try await c.appleAnswer(system: Self.system, prompt: prompt, more: more)
                        : try await c.complete(system: Self.system, prompt: prompt)
                    let all = sources + more.found
                    await MainActor.run {
                        let rec = AskRecord(question: q, answer: answer, sources: all, provider: providerName, date: Date())
                        self.history.insert(rec, at: 0)
                        if self.history.count > 100 { self.history.removeLast(self.history.count - 100) }
                        self.selected = rec.id
                        self.save(); self.busy = false; self.status = ""; self.draftQuestion = ""
                    }
                } catch {
                    await MainActor.run { self.busy = false; self.status = error.localizedDescription }
                }
            }
        }
    }

    func delete(_ id: UUID) { history.removeAll { $0.id == id }; save() }

    /// Sources of saved answers point at files; follow them when files are moved.
    func relocate(_ map: [String: String]) {
        history = history.map { r in
            var r = r
            r.sources = r.sources.map { var s = $0; if let n = map[s.path] { s.path = n }; return s }
            return r
        }
        save()
    }
    private func save() { if let d = try? JSONEncoder().encode(history) { defaults.set(d, forKey: "ai.history") } }
}
