import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

// The AI helper's providers and client, shared by the Mac and the iPad (Sources/PassageApple, ADR 0001 addendum).
// The plan providers run the user's own Codex or Claude Code program and exist only on the Mac.

/// The three ways to give Passage an AI helper:
/// on this device (free, nothing leaves it), with a plan the user already pays for (Mac), or with any API key.
enum AIMethod: String, CaseIterable, Identifiable {
    case onMac, plan, apiKey
    var id: String { rawValue }
    var title: String {
        switch self {
        case .onMac: return "On this \(Platform.deviceName)"
        case .plan: return "Your ChatGPT or Claude plan"
        case .apiKey: return "API key"
        }
    }
    var subtitle: String {
        switch self {
        case .onMac: return "Free and private. Nothing leaves your \(Platform.deviceName), except Ollama models marked cloud."
        case .plan: return "Uses the subscription you already have."
        case .apiKey: return "OpenAI, Claude, DeepSeek, Gemini, OpenRouter (free models) and more."
        }
    }
    var icon: String {
        switch self {
        case .onMac: return "laptopcomputer"
        case .plan: return "person.crop.circle.badge.checkmark"
        case .apiKey: return "key"
        }
    }
}

/// Every concrete provider. Most API providers speak the OpenAI chat format, so one client covers them.
enum AIProvider: String, CaseIterable, Identifiable {
    case off
    case apple, ollama, lmstudio                                   // on this Mac
    case codex, claudeCode                                         // a plan, through the user's own program
    case openai, anthropic, deepseek, openrouter, gemini, groq, mistral, custom   // API keys
    var id: String { rawValue }

    var method: AIMethod? {
        switch self {
        case .off: return nil
        case .apple, .ollama, .lmstudio: return .onMac
        case .codex, .claudeCode: return .plan
        default: return .apiKey
        }
    }

    var label: String {
        switch self {
        case .off: return "Off"
        case .apple: return "Apple Intelligence"
        case .ollama: return "Ollama"
        case .lmstudio: return "LM Studio"
        case .codex: return "ChatGPT plan (Codex)"
        case .claudeCode: return "Claude plan (Claude Code)"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic (Claude)"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .gemini: return "Google Gemini"
        case .groq: return "Groq"
        case .mistral: return "Mistral"
        case .custom: return "Other (OpenAI compatible)"
        }
    }

    /// Who receives the passages, for the permission question. Nil when nothing leaves the Mac.
    var company: String? {
        switch self {
        case .off, .apple, .ollama, .lmstudio: return nil
        case .codex, .openai: return "OpenAI"
        case .claudeCode, .anthropic: return "Anthropic"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter and the model provider it routes to"
        case .gemini: return "Google"
        case .groq: return "Groq"
        case .mistral: return "Mistral AI"
        case .custom: return "the server you entered"
        }
    }

    /// Ollama runs models whose name ends in "cloud" on ollama.com, although Passage talks to Ollama on this Mac.
    static func isOllamaCloud(_ model: String) -> Bool {
        let m = model.lowercased().trimmingCharacters(in: .whitespaces)
        return m.hasSuffix("-cloud") || m.hasSuffix(":cloud") || m.contains("-cloud:")
    }

    /// Who receives the passages with this model. Nil when nothing leaves the Mac.
    func recipient(model: String) -> String? {
        if self == .ollama && AIProvider.isOllamaCloud(model) { return "Ollama (ollama.com)" }
        return company
    }

    /// Where the permission for this provider and model is remembered. Ollama's cloud models have their own.
    func consentKey(_ prefix: String, server: String, model: String) -> String {
        if self == .ollama && AIProvider.isOllamaCloud(model) { return "\(prefix).ollama-cloud" }
        return consentKey(prefix, server: server)
    }

    /// Where a permission to send is remembered: per provider, and for your own server per host as well,
    /// so pointing Passage at a different server asks again.
    func consentKey(_ prefix: String, server: String) -> String {
        guard self == .custom else { return "\(prefix).\(rawValue)" }
        let host = URLComponents(string: server.trimmingCharacters(in: .whitespaces))?.host?.lowercased() ?? ""
        return "\(prefix).\(rawValue).\(host)"
    }

    /// Alert title for the permission question.
    var consentTitle: String {
        self == .custom ? "Send passages to your server?" : "Send passages to \(company ?? label)?"
    }

    /// Body of the permission question. `local` names the on-device option ("an AI on this Mac").
    func consentText(local: String) -> String {
        let to = company ?? label
        let terms = self == .custom
            ? "The terms of whoever runs that server apply to what it receives."
            : "\(to)'s own terms and privacy policy apply to what it receives."
        return "When you ask a question or fill the literature matrix, Passage sends your question and the matching passages from your library (up to about 14 short excerpts) to \(to) through \(label). \(self == .codex ? "Codex is a coding agent: Passage turns off its tools and gives it an empty folder, but it can still read files on this Mac, so a misleading passage could make it send more. Use it only for papers you may share." : "Nothing else from your library is sent.") \(terms) You can switch to \(local) or turn the helper off at any time in Settings."
    }

    /// OpenAI-compatible base URL (chat/completions and models live under it).
    var baseURL: String? {
        switch self {
        case .ollama: return "http://localhost:11434/v1"
        case .lmstudio: return "http://localhost:1234/v1"
        case .openai: return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .groq: return "https://api.groq.com/openai/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        default: return nil
        }
    }

    var needsKey: Bool { method == .apiKey }
    /// Where to get a key or the program.
    var getURL: URL? {
        switch self {
        case .ollama: return URL(string: "https://ollama.com/download")
        case .lmstudio: return URL(string: "https://lmstudio.ai")
        case .codex: return URL(string: "https://developers.openai.com/codex/cli")
        case .claudeCode: return URL(string: "https://code.claude.com/docs")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .openrouter: return URL(string: "https://openrouter.ai/keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")
        default: return nil
        }
    }

    /// A good first choice when the model list cannot be read. Empty means "the program's own default".
    var suggestedModel: String {
        switch self {
        case .anthropic: return "claude-opus-5-5"
        case .deepseek: return "deepseek-v4-flash"
        case .openrouter: return "openrouter/free"
        default: return ""
        }
    }

    var note: String {
        switch self {
        case .apple: return "Built into the system on a \(Platform.deviceName) with Apple Intelligence. Small model, so answers are shorter; good for questions, less for the literature matrix."
        case .ollama: return "Free app that runs open models (Llama, Qwen, Gemma, DeepSeek and others) on your Mac. Install it, download a model, and Passage finds it."
        case .lmstudio: return "Free app with a model browser. Start its local server (Developer tab) and Passage finds the loaded models."
        case .codex: return "Uses the Codex program signed in with your ChatGPT account, so answers count towards your ChatGPT plan, not an API bill. Experimental: Codex is a coding agent. Passage turns off its shell, web and app tools and runs it in an empty folder with read-only access, but a passage written to mislead an AI could still ask it to read files on this Mac, and the answer goes through OpenAI. For papers you can't share, choose an AI on this Mac."
        case .claudeCode: return "Uses the Claude Code program signed in with your Claude account. Experimental: check that your Claude plan allows use by other apps. The fully supported way is to use Passage inside Claude Desktop (below)."
        case .openrouter: return "One key for hundreds of models, including free ones (the openrouter/free router picks a free model). Free use has daily limits."
        case .deepseek: return "Low cost models; DeepSeek is a Chinese company, so check your university's rules for research data."
        case .custom: return "Any server that speaks the OpenAI chat format, for example a university AI gateway."
        default: return ""
        }
    }

    static var available: [AIProvider] {
        #if os(iOS)
        // no local servers or command line programs on an iPad
        return allCases.filter { ![.ollama, .lmstudio, .codex, .claudeCode].contains($0) }
        #elseif APPSTORE
        return allCases.filter { $0 != .codex && $0 != .claudeCode }
        #else
        return allCases
        #endif
    }
    static func list(_ m: AIMethod) -> [AIProvider] { available.filter { $0.method == m } }
}

enum AIError: LocalizedError {
    case notConfigured(String), failed(String), refused(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured(let s), .failed(let s), .refused(let s): return s
        }
    }
}

/// API keys live in the login keychain, never in preferences or in the index.
enum Keychain {
    static let service = "cloud.framewright.passage.ai"

    /// macOS has two keychains. Only the data protection keychain honours "this device only, when unlocked", but it
    /// needs an app identifier from Apple (Developer ID or the App Store); with Passage's own signature it answers
    /// errSecMissingEntitlement (checked 8.12.2026). So keys go there when it is available, otherwise to the login
    /// keychain as before, and a key found in the login keychain moves over once the new place works.
    private static func query(_ account: String, dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if dataProtection { q[kSecUseDataProtectionKeychain as String] = true }
        return q
    }
    private static func read(_ q: [String: Any]) -> (String?, OSStatus) {
        var q = q; q[kSecReturnData as String] = true
        var out: AnyObject?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        return ((out as? Data).flatMap { String(data: $0, encoding: .utf8) }, st)
    }
    private static func add(_ q: [String: Any], _ value: String) -> OSStatus {
        var add = q; add[kSecValueData as String] = Data(value.utf8)
        // this device only: a key does not travel in a backup to another device, where it would have to be entered again anyway
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let (dp, st) = read(query(account, dataProtection: true))
        if let dp { return dp }
        let legacy = read(query(account, dataProtection: false)).0
        if let legacy, st != errSecMissingEntitlement, add(query(account, dataProtection: true), legacy) == errSecSuccess {
            SecItemDelete(query(account, dataProtection: false) as CFDictionary)
        }
        return legacy
    }

    static func set(_ account: String, _ value: String?) {
        SecItemDelete(query(account, dataProtection: true) as CFDictionary)
        SecItemDelete(query(account, dataProtection: false) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        if add(query(account, dataProtection: true), value) != errSecSuccess {
            _ = add(query(account, dataProtection: false), value)
        }
    }
}

/// Runs one request against the chosen provider. A plain question in, plain text out: no tools, no files.
struct AIClient {
    var provider: AIProvider
    var model: String
    var baseURL: String? = nil     // for .custom

    /// How much text a request may carry; the on-device Apple model has a small context window.
    var maxPromptCharacters: Int { provider == .apple ? 9_000 : 60_000 }

    func complete(system: String, prompt: String) async throws -> String {
        let prompt = prompt.count > maxPromptCharacters ? String(prompt.prefix(maxPromptCharacters)) : prompt
        switch provider {
        case .off: throw AIError.notConfigured("The AI helper is off. Choose a way in Settings > AI Helper.")
        case .apple: return try await apple(system: system, prompt: prompt)
        #if os(macOS)
        case .codex: return try await codex(system: system, prompt: prompt)
        case .claudeCode: return try await claudeCode(system: system, prompt: prompt)
        #else
        case .codex, .claudeCode: throw AIError.notConfigured("\(provider.label) runs a program on a Mac and is not available here.")
        #endif
        case .anthropic: return try await anthropic(system: system, prompt: prompt)
        default: return try await openAICompatible(system: system, prompt: prompt)
        }
    }

    // MARK: Apple Intelligence (on device)

    static func appleStatus() -> (ok: Bool, message: String) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return (true, "Ready on this \(Platform.deviceName).")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return (false, "This \(Platform.deviceName) does not support Apple Intelligence.")
                case .appleIntelligenceNotEnabled:
                    return (false, "Turn on Apple Intelligence in \(Platform.deviceName == "Mac" ? "System Settings" : "Settings") > Apple Intelligence & Siri.")
                case .modelNotReady: return (false, "The model is still downloading. Try again later.")
                @unknown default: return (false, "Apple Intelligence is not available right now.")
                }
            @unknown default: return (false, "Apple Intelligence is not available right now.")
            }
        }
        #endif
        return (false, Platform.deviceName == "Mac" ? "Needs macOS 26 or later with Apple Intelligence." : "Needs iPadOS 26 or later with Apple Intelligence.")
    }

    private func apple(system: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let st = Self.appleStatus()
            guard st.ok else { throw AIError.notConfigured(st.message) }
            let session = LanguageModelSession(instructions: system)
            do {
                return try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                throw AIError.failed("Apple Intelligence could not answer: \(error.localizedDescription)")
            }
        }
        #endif
        throw AIError.notConfigured(Self.appleStatus().message)
    }

    /// Apple Intelligence fills a matrix row as a typed answer (guided generation): no JSON to parse, no
    /// missing fields. nil when Apple Intelligence is not the provider or not available; the caller then asks as text.
    func appleMatrixRow(system: String, prompt: String) async throws -> [String: String]? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *), provider == .apple {
            let st = Self.appleStatus()
            guard st.ok else { throw AIError.notConfigured(st.message) }
            let session = LanguageModelSession(instructions: system)
            do {
                let row = try await session.respond(to: prompt, generating: MatrixRowAnswer.self).content
                return ["sample": row.sample, "method": row.method, "findings": row.findings]
            } catch {
                throw AIError.failed("Apple Intelligence could not fill the row: \(error.localizedDescription)")
            }
        }
        #endif
        return nil
    }

    /// Apple Intelligence answers a question with a search tool: when the passages found first do not answer it,
    /// the model searches the library again in its own words, and the new passages are numbered after the first
    /// ones so its [n] references stay valid. Falls back to one plain answer if the tool run fails.
    func appleAnswer(system: String, prompt: String, more: AskMore) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let st = Self.appleStatus()
            guard st.ok else { throw AIError.notConfigured(st.message) }
            let tool = LibrarySearchTool(more: more)
            let session = LanguageModelSession(tools: [tool], instructions: system + " " + AskMore.toolNote)
            do {
                return try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                more.reset()
                return try await apple(system: system, prompt: prompt)
            }
        }
        #endif
        throw AIError.notConfigured(Self.appleStatus().message)
    }

    // MARK: OpenAI-compatible APIs and local servers

    func endpoint() throws -> String {
        let b = (provider == .custom ? (baseURL ?? "") : (provider.baseURL ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { throw AIError.notConfigured("Enter the server address in Settings > AI Helper.") }
        if let problem = Self.addressProblem(b) { throw AIError.notConfigured(problem) }
        return b.hasSuffix("/") ? String(b.dropLast()) : b
    }

    /// Why a server address cannot be used, or nil. The API key and the passages travel to this address, so it
    /// must be https; plain http is accepted only for a server on this device (Ollama, LM Studio, a local gateway).
    static func addressProblem(_ address: String) -> String? {
        guard let c = URLComponents(string: address), let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(), !host.isEmpty,
              c.user == nil, c.password == nil else {
            return "The server address is not a web address. It should look like https://example.edu/v1."
        }
        if scheme == "https" { return nil }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        if scheme == "http" && local { return nil }
        return "The server address must start with https://, so your key and passages are encrypted on the way. Plain http is accepted only for a server on this \(Platform.deviceName) (localhost)."
    }

    private func openAICompatible(system: String, prompt: String) async throws -> String {
        let base = try endpoint()
        guard !model.isEmpty else { throw AIError.notConfigured("Choose a model in Settings > AI Helper.") }
        guard let url = URL(string: base + "/chat/completions") else { throw AIError.notConfigured("The server address is not a web address.") }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = provider.method == .onMac ? 600 : 300
        if provider.needsKey {
            guard let key = Keychain.get(provider.rawValue) else { throw AIError.notConfigured("Add your \(provider.label) API key in Settings > AI Helper.") }
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if provider == .openrouter {
            r.setValue("https://github.com/framewright-hub/passage", forHTTPHeaderField: "HTTP-Referer")
            r.setValue("Passage", forHTTPHeaderField: "X-Title")
        }
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": model, "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await URLSession.shared.data(for: r) }
        catch { throw AIError.failed(Self.connectionHelp(provider, error)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw AIError.failed(Self.explain(provider, code: code, json: json, raw: data, model: model)) }
        let choice = (json["choices"] as? [[String: Any]])?.first
        let text = ((choice?["message"] as? [String: Any])?["content"] as? String ?? "")
        // some reasoning models put their thinking in <think> tags before the answer
        return text.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Anthropic API

    private func anthropic(system: String, prompt: String) async throws -> String {
        guard let key = Keychain.get("anthropic") else { throw AIError.notConfigured("Add your Anthropic API key in Settings > AI Helper.") }
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 300
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        let chosen = model.isEmpty ? AIProvider.anthropic.suggestedModel : model
        // Haiku has no server-side fallback, so the beta and the field are sent only for the other models (C5)
        let fallback = !chosen.lowercased().contains("haiku")
        if fallback { r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        var body: [String: Any] = [
            "model": chosen,
            "max_tokens": 16000,
            "system": system,
            "output_config": ["effort": "medium"],
            "messages": [["role": "user", "content": prompt]],
        ]
        if fallback { body["fallbacks"] = "default" }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await URLSession.shared.data(for: r) }
        catch { throw AIError.failed(Self.connectionHelp(provider, error)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw AIError.failed(Self.explain(provider, code: code, json: json, raw: data, model: model)) }
        if json["stop_reason"] as? String == "refusal" { throw AIError.refused("The model declined this request.") }
        let blocks = json["content"] as? [[String: Any]] ?? []
        return blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: errors in plain words

    static func connectionHelp(_ p: AIProvider, _ error: Error) -> String {
        switch p {
        case .ollama: return "Ollama is not running. Open the Ollama app (or run `ollama serve`) and try again."
        case .lmstudio: return "LM Studio's local server is not running. In LM Studio open the Developer tab and start the server."
        case .custom: return "Could not reach the server: \(error.localizedDescription)"
        default: return "Could not reach \(p.label). Check the internet connection. (\(error.localizedDescription))"
        }
    }

    static func message(from json: [String: Any], raw: Data) -> String {
        if let e = json["error"] as? [String: Any], let m = e["message"] as? String { return m }
        if let m = json["error"] as? String { return m }
        if let m = json["message"] as? String { return m }
        return String(decoding: raw.prefix(200), as: UTF8.self)
    }

    static func explain(_ p: AIProvider, code: Int, json: [String: Any], raw: Data, model: String) -> String {
        let m = message(from: json, raw: raw)
        let lower = m.lowercased()
        switch code {
        case 401, 403: return "\(p.label) did not accept the API key. Paste a new key in Settings > AI Helper."
        case 402: return "\(p.label) says the account has no credit left. Add credit on its website or choose a free option."
        case 404 where lower.contains("model") || lower.contains("not found"):
            return "\(p.label) has no model called \u{201C}\(model)\u{201D}. Choose one from the list in Settings > AI Helper."
        case 429: return "\(p.label) is limiting requests right now (rate limit or daily free quota). Wait a little or choose another model."
        default:
            if lower.contains("model") && (lower.contains("not") || lower.contains("invalid") || lower.contains("unknown")) {
                return "\(p.label) cannot use the model \u{201C}\(model)\u{201D}. Choose one from the list in Settings > AI Helper."
            }
            return "\(p.label) answered with an error (\(code)): \(m)"
        }
    }

    // MARK: model lists

    /// Models the provider offers to this user, for the picker. Empty when it cannot be read.
    static func models(for p: AIProvider, baseURL: String? = nil) async -> [String] {
        switch p {
        case .ollama:
            // the native list has nicer names than /v1/models and works with every Ollama version
            guard let d = try? await get("http://localhost:11434/api/tags", key: nil),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            return ((o["models"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.sorted()
        case .anthropic:
            guard let key = Keychain.get("anthropic"),
                  let d = try? await get("https://api.anthropic.com/v1/models?limit=100", key: nil,
                                          headers: ["x-api-key": key, "anthropic-version": "2026-10-21"]),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            return ((o["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        #if os(macOS)
        case .codex:
            // the catalog of models this ChatGPT account may use; models marked for listing come first
            let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
            guard let tool = findTool("codex"),
                  let (code, out, _) = try? await run(tool, ["debug", "models"], input: "", cwd: dir, timeout: 30), code == 0,
                  let o = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return [] }
            let items = (o["models"] as? [[String: Any]]) ?? []
            let skip = ["review", "reserve", "embedding"]
            let usable = items.filter { m in let s = (m["slug"] as? String ?? "").lowercased(); return !s.isEmpty && !skip.contains { s.contains($0) } }
            let listed = usable.filter { $0["visibility"] as? String == "list" }.compactMap { $0["slug"] as? String }
            let other = usable.filter { $0["visibility"] as? String != "list" }.compactMap { $0["slug"] as? String }
            return listed + other
        case .claudeCode:
            return ["sonnet", "opus", "haiku"]
        #else
        case .codex, .claudeCode:
            return []
        #endif
        case .apple, .off:
            return []
        default:
            let base = (p == .custom ? (baseURL ?? "") : (p.baseURL ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty, addressProblem(base) == nil else { return [] }   // never send a key to an address chat would refuse
            let key = p.needsKey ? Keychain.get(p.rawValue) : nil
            if p.needsKey && key == nil && p != .openrouter { return [] }
            guard let d = try? await get((base.hasSuffix("/") ? String(base.dropLast()) : base) + "/models", key: key),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            var ids = ((o["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
            // Gemini lists "models/gemini-...", the chat endpoint wants the bare name
            ids = ids.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            if p == .openrouter {
                // free models first, then the rest
                let free = ids.filter { $0.hasSuffix(":free") }.sorted()
                return ["openrouter/free"] + free + ids.filter { !$0.hasSuffix(":free") && $0 != "openrouter/free" }.sorted()
            }
            // leave out models that cannot chat (embeddings, speech, images)
            return ids.filter { id in !["embed", "whisper", "tts", "dall-e", "image", "moderation", "audio", "transcribe"].contains { id.lowercased().contains($0) } }.sorted()
        }
    }

    static func get(_ url: String, key: String?, headers: [String: String] = [:]) async throws -> Data {
        guard let address = URL(string: url) else { throw AIError.failed("address") }
        var r = URLRequest(url: address)
        r.timeoutInterval = 8
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AIError.failed("status") }
        return d
    }

    // MARK: programs installed by the user (their own sign-in; the app never sees a token). Mac only.
    #if os(macOS)

    static func findTool(_ name: String) -> String? {
        let home = NSHomeDirectory()
        let dirs = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                    "\(home)/.npm-global/bin", "\(home)/.bun/bin", "/usr/bin"]
        return dirs.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ tool: String, _ args: [String], input: String, cwd: URL, timeout: TimeInterval = 300) async throws -> (Int32, String, String) {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                p.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = [URL(fileURLWithPath: tool).deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                               "/usr/bin", "/bin", env["PATH"] ?? ""].joined(separator: ":")
                // a plan sign-in must not be overridden by keys or endpoints set for other tools
                for k in env.keys where k.hasPrefix("CLAUDE_CODE_") || k == "CLAUDECODE" || k.hasPrefix("ANTHROPIC_") || k.hasPrefix("OPENAI_") || k.hasPrefix("CODEX_") {
                    env[k] = nil
                }
                p.environment = env
                let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
                p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
                do { try p.run() } catch { cont.resume(throwing: AIError.failed("Cannot start \(tool): \(error.localizedDescription)")); return }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                var out = Data(), err = Data()
                let g = DispatchGroup()
                g.enter(); DispatchQueue.global().async { out = outPipe.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                g.enter(); DispatchQueue.global().async { err = errPipe.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                // The program may quit before it has read its input (not signed in, an option it does not know).
                // Writing to the closed pipe must fail quietly, not end Passage (SIGPIPE is ignored, see main.swift);
                // the output is read at the same time, so a long prompt cannot block against a full pipe.
                try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? inPipe.fileHandleForWriting.close()
                g.wait(); p.waitUntilExit(); timer.cancel()
                cont.resume(returning: (p.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self)))
            }
        }
    }

    static func scratchDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("passage-ai-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Whether the program is installed and signed in. Codex can tell; Claude Code is checked by its first answer.
    static func planStatus(_ p: AIProvider) async -> (ok: Bool, message: String) {
        let name = p == .codex ? "codex" : "claude"
        guard let tool = findTool(name) else {
            return (false, p == .codex ? "Codex is not installed." : "Claude Code is not installed.")
        }
        let dir = scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        if p == .codex {
            let (code, out, err) = (try? await run(tool, ["login", "status"], input: "", cwd: dir, timeout: 20)) ?? (1, "", "")
            let text = (out + err).lowercased()
            if code == 0 && !text.contains("not logged") { return (true, "Signed in to Codex.") }
            return (false, "Codex is installed but not signed in. Run `codex login` in Terminal.")
        }
        // Claude Code reports its sign-in as JSON
        let (_, out, _) = (try? await run(tool, ["auth", "status", "--json"], input: "", cwd: dir, timeout: 20)) ?? (1, "", "")
        if let start = out.firstIndex(of: "{"), let end = out.lastIndex(of: "}"),
           let o = try? JSONSerialization.jsonObject(with: Data(out[start...end].utf8)) as? [String: Any],
           let logged = o["loggedIn"] as? Bool {
            if logged {
                let how = (o["authMethod"] as? String).map { $0 == "none" ? "" : " (\($0))" } ?? ""
                return (true, "Signed in to Claude Code\(how).")
            }
            return (false, "Claude Code is installed but not signed in. Run `claude auth login` in Terminal.")
        }
        return (true, "Claude Code is installed. Test the connection to check the sign-in.")
    }

    static func lastLine(_ s: String) -> String {
        let lines = s.split(separator: "\n").map(String.init).filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.lowercased().hasPrefix("warning") && !t.contains("Permission allow rule") && !t.contains("Permission deny rule")
                && !t.hasPrefix("hook:") && !t.contains("rmcp::transport")
        }
        return lines.last(where: { $0.lowercased().contains("error") }) ?? lines.last ?? "no message"
    }

    /// Codex and Claude Code errors in plain words.
    static func explainPlan(_ p: AIProvider, _ raw: String, model: String) -> String {
        let line = lastLine(raw), lower = raw.lowercased()
        if lower.contains("not supported") || lower.contains("model_not_found") || lower.contains("not in accessible catalog") {
            return "Your \(p == .codex ? "ChatGPT" : "Claude") plan cannot use the model \u{201C}\(model)\u{201D}. Choose \u{201C}Default\u{201D} in Settings > AI Helper."
        }
        if lower.contains("not logged") || lower.contains("login") || lower.contains("authenticate") || lower.contains("oauth") {
            return p == .codex ? "Codex is not signed in. Run `codex login` in Terminal, then test again."
                               : "Claude Code is not signed in (or the sign-in expired). Run `claude auth login` in Terminal, sign in, then test again."
        }
        if lower.contains("usage limit") || lower.contains("rate limit") || lower.contains("quota") {
            return "Your plan's usage limit is reached for now. Try again later or choose another way."
        }
        return "\(p.label) stopped: \(line)"
    }

    /// True when an older version of the program refused an option it does not know yet.
    static func unknownOption(_ output: String) -> Bool {
        let l = output.lowercased()
        return l.contains("unknown option") || l.contains("unexpected argument") || l.contains("unrecognized option") || l.contains("unknown argument")
    }

    private func claudeCode(system: String, prompt: String) async throws -> String {
        guard let tool = Self.findTool("claude") else {
            throw AIError.notConfigured("Claude Code is not installed. Install it, sign in once in Terminal with `claude`, then try again.")
        }
        let dir = Self.scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        var args = ["-p", "--output-format", "text", "--tools", "", "--system-prompt", system, "--no-session-persistence"]
        if !model.isEmpty { args += ["--model", model] }
        // Passages come from PDFs anyone may have written, so the program gets no tools at all and none of the
        // user's own Claude Code setup: --safe-mode leaves out their CLAUDE.md, hooks, plugins and MCP servers
        // (the sign-in is kept), --strict-mcp-config the MCP servers on versions without safe mode.
        var (code, out, err): (Int32, String, String) = (1, "", "")
        for extra in [["--safe-mode", "--strict-mcp-config"], ["--strict-mcp-config"], []] {
            (code, out, err) = try await Self.run(tool, args + extra, input: prompt, cwd: dir)
            if code == 0 || !Self.unknownOption(out + err) { break }
        }
        guard code == 0 else { throw AIError.failed(Self.explainPlan(.claudeCode, out + "\n" + err, model: model)) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func codex(system: String, prompt: String) async throws -> String {
        guard let tool = Self.findTool("codex") else {
            throw AIError.notConfigured("Codex is not installed. Install it, sign in once in Terminal with `codex login`, then try again.")
        }
        let dir = Self.scratchDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let answer = dir.appendingPathComponent("answer.txt")
        var args = ["exec", "--ephemeral", "--skip-git-repo-check", "-s", "read-only", "-C", dir.path, "-o", answer.path]
        // no model chosen: take the first one the account's catalog offers, because the default in the user's
        // own Codex settings may name a model the plan cannot use
        var m = model
        if m.isEmpty { m = await Self.models(for: .codex).first ?? "" }
        if !m.isEmpty { args += ["-m", m] }
        // Passages come from PDFs anyone may have written. --ignore-user-config keeps the MCP servers and other
        // tools of the user's own Codex settings out of this run (the sign-in is kept); the sandbox stays read-only.
        // Codex is a coding agent. Passage needs only text back, so its tools are turned off as far as the CLI allows
        // (checked with `codex features list` on codex-cli 0.153): no shell, no browser, no computer use, no apps,
        // no images, no web search. What is left runs in an empty folder in a read-only sandbox.
        let quiet = ["--ignore-user-config", "-c", "web_search=\"disabled\""]
            + ["shell_tool", "apps", "browser_use", "browser_use_external", "computer_use", "in_app_browser", "view_image", "image_generation"]
                .flatMap { ["--disable", $0] }
        var (code, out, err) = try await Self.run(tool, args + quiet, input: system + "\n\n" + prompt, cwd: dir)
        if code != 0, Self.unknownOption(out + err) { (code, out, err) = try await Self.run(tool, args, input: system + "\n\n" + prompt, cwd: dir) }
        guard code == 0, let text = try? String(contentsOf: answer, encoding: .utf8) else {
            throw AIError.failed(Self.explainPlan(.codex, out + "\n" + err, model: m))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
#endif
}

/// Passages the on-device model found with its search tool during one question, numbered after the first ones.
final class AskMore: @unchecked Sendable {
    static let toolNote = "If the passages do not answer the question, call searchLibrary with other words; it returns more numbered passages you may cite the same way."
    /// The on-device model has a small context window, so it gets at most this many extra passages.
    static let limit = 4
    private let lock = NSLock()
    private let start: Int
    private var seen: Set<String>
    private(set) var found: [AskSource] = []
    private(set) var searches = 0
    let search: @Sendable (String, Int) async -> [AskSource]

    init(first: [AskSource], search: @escaping @Sendable (String, Int) async -> [AskSource]) {
        start = first.count; seen = Set(first.map(\.text)); self.search = search
    }

    func reset() { lock.withLock { found = [] } }

    /// New passages for a query, numbered on from the last one, as the text the model reads.
    func next(_ query: String) async -> String {
        let (room, n) = lock.withLock { () -> (Int, Int) in searches += 1; return (Self.limit - found.count, searches) }
        guard room > 0, n <= 3 else { return "No more searches. Answer from the passages you have." }
        let hits = await search(query, 6)
        let added = lock.withLock { () -> [AskSource] in
            var added: [AskSource] = []
            for var s in hits where !seen.contains(s.text) && added.count < min(2, room) {
                seen.insert(s.text)
                s.n = start + found.count + added.count + 1
                added.append(s)
            }
            found += added
            return added
        }
        if added.isEmpty { return "Nothing new in the library for \u{201C}\(query)\u{201D}." }
        return added.map { "[\($0.n)] \($0.title), \($0.citation)\n\($0.text)" }.joined(separator: "\n\n")
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable(description: "One row of a literature review matrix, taken only from the passages")
struct MatrixRowAnswer {
    @Guide(description: "Who and how many were studied (participants, cases, documents or data set), at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var sample: String
    @Guide(description: "Design and measures, at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var method: String
    @Guide(description: "Main results, at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var findings: String
}

@available(macOS 26.0, iOS 26.0, *)
struct LibrarySearchTool: Tool {
    let name = "searchLibrary"
    let description = "Searches the student's own library for more passages on a topic. Returns numbered passages with their citations."
    let more: AskMore

    @Generable
    struct Arguments {
        @Guide(description: "What to look for, in a few plain words")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String { await more.next(arguments.query) }
}
#endif
