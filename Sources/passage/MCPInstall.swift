import SwiftUI
import AppKit

/// Adds Passage as a local MCP server to Claude Desktop and to the ChatGPT desktop app / Codex
/// (both read ~/.codex/config.toml). Only on the user's click; a backup of each file is kept next to it.
enum MCPInstall {
    static var command: String { Bundle.main.executablePath ?? "/Applications/Passage.app/Contents/MacOS/Passage" }
    static var claudeConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }
    static var codexConfig: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/config.toml") }

    static var claudeJSON: String {
        """
        "passage": {
          "command": "\(tomlEscaped(command))",
          "args": ["mcp"]
        }
        """
    }
    static var codexTOML: String {
        """
        [mcp_servers.passage]
        command = "\(tomlEscaped(command))"
        args = ["mcp"]
        """
    }

    /// The path inside a TOML basic string: a folder name with a quote or backslash must not end the string early.
    static func tomlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .components(separatedBy: .newlines).joined(separator: " ")
    }

    /// The app may be started from a build folder or a download; configs should point at /Applications.
    static var inApplications: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }

    static func backup(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let b = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".passage-backup")
        try? FileManager.default.removeItem(at: b)
        try? FileManager.default.copyItem(at: url, to: b)
    }

    // MARK: Claude Desktop (JSON)

    static func claudeInstalled(at url: URL = claudeConfig) -> Bool {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["mcpServers"] as? [String: Any] else { return false }
        return s["passage"] != nil
    }

    /// Adds or replaces mcpServers.passage and keeps everything else in the file.
    static func addToClaude(at url: URL = claudeConfig) throws {
        var root: [String: Any] = [:]
        if let d = try? Data(contentsOf: url), !d.isEmpty {
            guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                throw NSError(domain: "Passage", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Claude Desktop settings file could not be read, so it was left unchanged."])
            }
            root = o
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers["passage"] = ["command": command, "args": ["mcp"]]
        root["mcpServers"] = servers
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        backup(url)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    static func removeFromClaude(at url: URL = claudeConfig) throws {
        guard let d = try? Data(contentsOf: url), var root = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              var servers = root["mcpServers"] as? [String: Any] else { return }
        servers["passage"] = nil
        root["mcpServers"] = servers
        backup(url)
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: url, options: .atomic)
    }

    // MARK: ChatGPT desktop and Codex (TOML)

    static func codexInstalled(at url: URL = codexConfig) -> Bool {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").components(separatedBy: .newlines)
            .contains { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.passage]" }
    }

    /// The file without the [mcp_servers.passage] table (and its sub-tables).
    static func withoutPassage(_ text: String) -> String {
        var out: [String] = [], skipping = false
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                skipping = t == "[mcp_servers.passage]" || t.hasPrefix("[mcp_servers.passage.")
            }
            if !skipping { out.append(line) }
        }
        while out.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    static func addToCodex(at url: URL = codexConfig) throws {
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let text = withoutPassage(old) + (old.isEmpty ? "" : "\n\n") + codexTOML + "\n"
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        backup(url)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func removeFromCodex(at url: URL = codexConfig) throws {
        guard let old = try? String(contentsOf: url, encoding: .utf8) else { return }
        backup(url)
        try (withoutPassage(old) + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

struct MCPSettingsSection: View {
    @StateObject private var message = Box("")
    @StateObject private var tick = Box(0)

    var body: some View {
        let _ = tick.value
        SwiftUI.Section("Use Passage inside Claude or ChatGPT") {
            Text("Claude Desktop and the ChatGPT app can call Passage as a tool (MCP). You ask in Claude or ChatGPT with your own plan; it searches your library here and quotes only what Passage returns, with page and APA citation. Only the passages a tool returns are sent to that app.")
                .font(.caption).foregroundStyle(.secondary)
            if !MCPInstall.inApplications {
                Label("Move Passage to the Applications folder first, so the setting keeps working.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack(alignment: .top, spacing: 10) {
                card("Claude Desktop", "Uses your Claude plan.", "bubble.left.and.text.bubble.right", installed: MCPInstall.claudeInstalled(),
                     add: { try MCPInstall.addToClaude() }, remove: { try MCPInstall.removeFromClaude() },
                     after: "Restart Claude Desktop. Passage appears under the tools (search and tools menu).")
                card("ChatGPT app and Codex", "Uses your ChatGPT plan.", "terminal", installed: MCPInstall.codexInstalled(),
                     add: { try MCPInstall.addToCodex() }, remove: { try MCPInstall.removeFromCodex() },
                     after: "Restart the ChatGPT app or Codex. In ChatGPT it is listed in Settings > MCP servers.")
            }
            DisclosureGroup("Set it up by hand") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Claude Desktop, inside \"mcpServers\" in claude_desktop_config.json:").font(.caption)
                    Text(MCPInstall.claudeJSON).font(.caption.monospaced()).textSelection(.enabled)
                    Text("ChatGPT app and Codex, in ~/.codex/config.toml:").font(.caption)
                    Text(MCPInstall.codexTOML).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if !message.value.isEmpty { Text(message.value).font(.caption).foregroundStyle(.secondary) }
        }
    }

    func card(_ title: String, _ subtitle: String, _ icon: String, installed: Bool,
              add: @escaping () throws -> Void, remove: @escaping () throws -> Void, after: String) -> some View {
        OptionCard(icon: icon, title: title, subtitle: subtitle, done: installed, minHeight: 108) {
            Text(installed ? "Passage is added." : "Not added.").font(.caption).foregroundStyle(installed ? Appearance.shared.success : .secondary)
            HStack {
                if installed {
                    Button("Remove") { run(remove, "Removed from \(title).") }
                } else {
                    Button("Add Passage") { run(add, "Added to \(title). \(after) A backup of the old settings file was kept next to it.") }
                }
            }
            .controlSize(.small).padding(.top, 2)
        }
    }

    func run(_ f: () throws -> Void, _ ok: String) {
        do { try f(); message.value = ok } catch { message.value = error.localizedDescription }
        tick.value += 1
    }
}
