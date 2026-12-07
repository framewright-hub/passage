import AppKit
import Foundation
import Security
import Combine
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The three ways to give Passage an AI helper:
/// on this Mac (free, nothing leaves the Mac), with a plan the user already pays for, or with any API key.
enum AIMethod: String, CaseIterable, Identifiable {
    case onMac, plan, apiKey
    var id: String { rawValue }
    var title: String {
        switch self {
        case .onMac: return "On this Mac"
        case .plan: return "Your ChatGPT or Claude plan"
        case .apiKey: return "API key"
        }
    }
    var subtitle: String {
        switch self {
        case .onMac: return "Free and private. Nothing leaves your Mac."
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
        case .apple: return "Built into macOS on Macs with Apple Intelligence. Small model, so answers are shorter; good for questions, less for the literature matrix."
        case .ollama: return "Free app that runs open models (Llama, Qwen, Gemma, DeepSeek and others) on your Mac. Install it, download a model, and Passage finds it."
        case .lmstudio: return "Free app with a model browser. Start its local server (Developer tab) and Passage finds the loaded models."
        case .codex: return "Uses the Codex program signed in with your ChatGPT account, so answers count towards your ChatGPT plan, not an API bill."
        case .claudeCode: return "Uses the Claude Code program signed in with your Claude account. Experimental: check that your Claude plan allows use by other apps. The fully supported way is to use Passage inside Claude Desktop (below)."
        case .openrouter: return "One key for hundreds of models, including free ones (the openrouter/free router picks a free model). Free use has daily limits."
        case .deepseek: return "Low cost models; DeepSeek is a Chinese company, so check your university's rules for research data."
        case .custom: return "Any server that speaks the OpenAI chat format, for example a university AI gateway."
        default: return ""
        }
    }

    static var available: [AIProvider] {
        #if APPSTORE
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
    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ account: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base; add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(add as CFDictionary, nil)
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
        case .codex: return try await codex(system: system, prompt: prompt)
        case .claudeCode: return try await claudeCode(system: system, prompt: prompt)
        case .anthropic: return try await anthropic(system: system, prompt: prompt)
        default: return try await openAICompatible(system: system, prompt: prompt)
        }
    }

    // MARK: Apple Intelligence (on device)

    static func appleStatus() -> (ok: Bool, message: String) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return (true, "Ready on this Mac.")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return (false, "This Mac does not support Apple Intelligence.")
                case .appleIntelligenceNotEnabled: return (false, "Turn on Apple Intelligence in System Settings > Apple Intelligence & Siri.")
                case .modelNotReady: return (false, "The model is still downloading. Try again later.")
                @unknown default: return (false, "Apple Intelligence is not available right now.")
                }
            @unknown default: return (false, "Apple Intelligence is not available right now.")
            }
        }
        #endif
        return (false, "Needs macOS 26 or later with Apple Intelligence.")
    }

    private func apple(system: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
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
        if #available(macOS 26.0, *), provider == .apple {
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
        if #available(macOS 26.0, *) {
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
    /// must be https; plain http is accepted only for a server on this Mac (Ollama, LM Studio, a local gateway).
    static func addressProblem(_ address: String) -> String? {
        guard let c = URLComponents(string: address), let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(), !host.isEmpty,
              c.user == nil, c.password == nil else {
            return "The server address is not a web address. It should look like https://example.edu/v1."
        }
        if scheme == "https" { return nil }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        if scheme == "http" && local { return nil }
        return "The server address must start with https://, so your key and passages are encrypted on the way. Plain http is accepted only for a server on this Mac (localhost)."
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
        r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model.isEmpty ? AIProvider.anthropic.suggestedModel : model,
            "max_tokens": 16000,
            "system": system,
            "output_config": ["effort": "medium"],
            "fallbacks": "default",
            "messages": [["role": "user", "content": prompt]],
        ]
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

    // MARK: programs installed by the user (their own sign-in; the app never sees a token)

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
        var (code, out, err) = try await Self.run(tool, args + ["--ignore-user-config"], input: system + "\n\n" + prompt, cwd: dir)
        if code != 0, Self.unknownOption(out + err) { (code, out, err) = try await Self.run(tool, args, input: system + "\n\n" + prompt, cwd: dir) }
        guard code == 0, let text = try? String(contentsOf: answer, encoding: .utf8) else {
            throw AIError.failed(Self.explainPlan(.codex, out + "\n" + err, model: m))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One question to the library and its answer, kept so it can be read again.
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
@available(macOS 26.0, *)
@Generable(description: "One row of a literature review matrix, taken only from the passages")
struct MatrixRowAnswer {
    @Guide(description: "Who and how many were studied (participants, cases, documents or data set), at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var sample: String
    @Guide(description: "Design and measures, at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var method: String
    @Guide(description: "Main results, at most 35 words, ending with the passage numbers used like [2][5]; Not reported in the indexed text if absent")
    var findings: String
}

@available(macOS 26.0, *)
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

struct AskRecord: Identifiable, Codable {
    var id = UUID()
    var question: String
    var answer: String
    var sources: [AskSource]
    var provider: String
    var date: Date
}

struct AskSource: Codable, Hashable {
    var n: Int
    var title: String
    var citation: String
    var text: String
    var path: String
    var pageIndex: Int?
}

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
        guard let company = provider.company else { return true }
        let key = "ai.consent.\(provider.rawValue)"
        if UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = "Send passages to \(company)?"
        a.informativeText = "When you ask a question or fill the literature matrix, Passage sends your question and the matching passages from your library (up to about 14 short excerpts) to \(company) through \(provider.label). Nothing else from your library is sent. \(company)'s own terms and privacy policy apply to what it receives. You can switch to an AI on this Mac or turn the helper off at any time in Settings."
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

    static let system = """
    You help a PhD student find what their own reading says. You get numbered passages from the student's \
    library and a question. Answer only from those passages. After every claim, cite the passage number in \
    square brackets, like [2] or [1][3]. If the passages do not answer the question, say so plainly and say \
    what is missing; never fill gaps from general knowledge. Quote short phrases exactly when wording matters. \
    Write in plain academic English, at most 250 words, no headings.
    """

    /// Searches the library, sends the question with the passages found, stores the answer.
    func ask(_ question: String, lib: Library) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, !busy else { return }
        guard ensureConsent() else { status = "Not sent: permission was not given."; return }
        busy = true; status = "Finding passages…"
        let limit = provider == .apple ? 5 : 8   // the on-device model has a small context window
        lib.search(q, limit: limit) { hits in
            let usable = hits.filter { !$0.text.isEmpty }
            let sources = usable.enumerated().map { i, h in
                AskSource(n: i + 1, title: h.title, citation: lib.citation(h), text: h.text, path: h.path, pageIndex: h.pageIndex)
            }
            guard !sources.isEmpty else {
                self.busy = false; self.status = "Nothing in your library matches this question."
                return
            }
            let block = sources.map { "[\($0.n)] \($0.title), \($0.citation)\n\($0.text)" }.joined(separator: "\n\n")
            let prompt = "Passages:\n\n\(block)\n\nQuestion: \(q)"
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
