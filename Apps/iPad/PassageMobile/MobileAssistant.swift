import Foundation
import Combine

/// The AI helper on the iPad, as on the Mac: Apple Intelligence on this iPad, or an API key the student brings
/// (keys in the Keychain, never in preferences). It only ever sees the passages search found and must cite them
/// (AIPrompts). Nothing goes to a company before the student has said yes for that provider.
@MainActor
final class MobileAssistant: ObservableObject {
    private let d = UserDefaults.standard
    enum Key {
        static let provider = "mobile.ai.provider", models = "mobile.ai.models", customURL = "mobile.ai.customURL"
        static let history = "mobile.ai.history"
        static let consentPrefix = "mobile.ai.consent"   // AIProvider.consentKey adds the provider, and the host for your own server
    }

    @Published var provider: AIProvider { didSet { d.set(provider.rawValue, forKey: Key.provider); status = ""; statusOK = nil; refresh() } }
    @Published private(set) var models: [String: String] { didSet { d.set(models, forKey: Key.models) } }
    @Published var customURL: String { didSet { d.set(customURL, forKey: Key.customURL) } }
    @Published private(set) var status = ""
    @Published private(set) var statusOK: Bool?
    @Published private(set) var busy = false
    @Published private(set) var history: [AskRecord] = []
    @Published var selected: UUID?
    @Published private(set) var available: [AIProvider: [String]] = [:]
    @Published private(set) var loadingModels = false
    /// Set when a provider needs the student's yes before passages go to it; the view asks.
    @Published var consentFor: AIProvider?
    private var afterConsent: (() -> Void)?

    init() {
        let saved = UserDefaults.standard.string(forKey: Key.provider) ?? ""
        var p = AIProvider(rawValue: saved) ?? .off
        if !AIProvider.available.contains(p) { p = .off }
        provider = p
        models = UserDefaults.standard.dictionary(forKey: Key.models) as? [String: String] ?? [:]
        customURL = UserDefaults.standard.string(forKey: Key.customURL) ?? ""
        if let data = UserDefaults.standard.data(forKey: Key.history), let h = try? JSONDecoder().decode([AskRecord].self, from: data) { history = h }
    }

    var model: String {
        get { models[provider.rawValue] ?? provider.suggestedModel }
        set { models[provider.rawValue] = newValue }
    }
    var client: AIClient { AIClient(provider: provider, model: model, baseURL: customURL) }
    var isOn: Bool { provider != .off }

    func hasKey(_ p: AIProvider) -> Bool { Keychain.get(p.rawValue) != nil }
    func setKey(_ p: AIProvider, _ v: String) {
        Keychain.set(p.rawValue, v.trimmingCharacters(in: .whitespacesAndNewlines))
        objectWillChange.send()
        loadModels(p)
    }

    func refresh() { if provider != .off { loadModels(provider) } }

    func loadModels(_ p: AIProvider) {
        guard p != .off, p != .apple else { return }
        loadingModels = true
        let url = customURL
        Task {
            let list = await AIClient.models(for: p, baseURL: url)
            available[p] = list
            loadingModels = false
            // keep the chosen model when the provider still offers it, otherwise the suggestion or the first one
            let current = models[p.rawValue] ?? ""
            if !list.isEmpty, current.isEmpty || !list.contains(current) {
                models[p.rawValue] = list.contains(p.suggestedModel) ? p.suggestedModel : list[0]
            }
        }
    }

    // MARK: permission

    /// Runs `action` once the student has allowed sending passages to this provider (asked once per provider;
    /// never asked for Apple Intelligence, which runs on the iPad). App Store guideline 5.1.2(i).
    func withConsent(_ action: @escaping () -> Void) {
        guard provider != .off else { return }
        guard provider.company != nil, !d.bool(forKey: provider.consentKey(Key.consentPrefix, server: customURL)) else { action(); return }
        afterConsent = action
        consentFor = provider
    }

    func answerConsent(_ allow: Bool) {
        if allow, let p = consentFor { d.set(true, forKey: p.consentKey(Key.consentPrefix, server: customURL)); afterConsent?() }
        else { status = "Not sent: permission was not given."; statusOK = false }
        afterConsent = nil; consentFor = nil
    }

    static func consentText(_ p: AIProvider) -> String {
        p.consentText(local: "Apple Intelligence on this iPad")
    }

    // MARK: asking

    func testConnection() {
        withConsent { [self] in
            busy = true; status = "Asking \(provider.label) for a short reply…"; statusOK = nil
            let c = client, started = Date()
            Task {
                do {
                    let r = try await c.complete(system: "Reply with the single word OK.", prompt: "Connection test.")
                    status = "Working. \(provider.label) answered \u{201C}\(r.prefix(30))\u{201D} in \(String(format: "%.1f", Date().timeIntervalSince(started))) s."
                    statusOK = true
                } catch { status = error.localizedDescription; statusOK = false }
                busy = false
            }
        }
    }

    /// Searches the library, sends the question with the passages found, keeps the answer.
    func ask(_ question: String, library: MobileLibrary) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, !busy else { return }
        withConsent { [self] in
            busy = true; status = "Finding passages…"; statusOK = nil
            Task {
                let hits = (await library.search(q, filter: "all") ?? []).filter { !$0.text.isEmpty }
                    .prefix(AIPrompts.askLimit(onDevice: provider == .apple))
                let sources = hits.enumerated().map { i, h in
                    AskSource(n: i + 1, title: h.title, citation: MobileLibrary.citation(h), text: h.text, path: h.path, pageIndex: h.pageIndex)
                }
                guard !sources.isEmpty else { busy = false; status = "Nothing in your library matches this question."; return }
                status = "Asking \(provider.label)…"
                let name = provider.label + (model.isEmpty ? "" : " \u{00B7} \(model)")
                do {
                    let answer = try await client.complete(system: AIPrompts.ask, prompt: AIPrompts.askPrompt(question: q, sources: sources))
                    let rec = AskRecord(question: q, answer: answer, sources: sources, provider: name, date: Date())
                    history.insert(rec, at: 0)
                    if history.count > 100 { history.removeLast(history.count - 100) }
                    selected = rec.id
                    save(); status = ""
                } catch { status = error.localizedDescription; statusOK = false }
                busy = false
            }
        }
    }

    func delete(_ id: UUID) {
        history.removeAll { $0.id == id }
        if selected == id { selected = nil }
        save()
    }

    private func save() { if let data = try? JSONEncoder().encode(history) { d.set(data, forKey: Key.history) } }

    // MARK: literature matrix

    @Published private(set) var filling: Set<String> = []

    /// Reads the paper's passages most likely to describe sample, method and results and fills its matrix row.
    func fillMatrix(_ doc: DocRow, library: MobileLibrary) {
        let key = doc.citekey
        guard !filling.contains(key) else { return }
        guard provider != .off else { status = "Turn on the AI helper in Settings first."; return }
        withConsent { [self] in
            filling.insert(key); status = "Reading \(doc.title)…"; statusOK = nil
            Task {
                let chosen = AIPrompts.matrixPassages(await library.withStore { try $0.passages(docID: doc.id) } ?? [])
                do {
                    let raw = try await client.complete(system: AIPrompts.matrix, prompt: AIPrompts.matrixPrompt(title: doc.title, passages: chosen))
                    let row = AIPrompts.parseMatrix(raw)
                    if row.isEmpty { status = "The answer could not be read. Try again." }
                    else { library.study.fillFromAI(key, row); status = "" }
                } catch { status = error.localizedDescription; statusOK = false }
                filling.remove(key)
            }
        }
    }
}
