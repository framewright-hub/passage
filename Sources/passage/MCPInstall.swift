import SwiftUI
import AppKit

/// Adds Passage as a local MCP server to Claude Desktop and to the ChatGPT desktop app / Codex
/// (both read ~/.codex/config.toml). Only on the user's click; a backup of each file is kept next to it.
enum MCPInstall {
    static var command: String { Bundle.main.executablePath ?? "/Applications/Passage.app/Contents/MacOS/Passage" }
    static var claudeConfig: URL {
        home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }
    static var codexConfig: URL { home.appendingPathComponent(".codex/config.toml") }
    /// Where the Claude and Codex settings live. PASSAGE_HOME is for testing only, like PASSAGE_SUPPORT_DIR, so a
    /// test copy never writes to the real settings of the person running it.
    static var home: URL {
        ProcessInfo.processInfo.environment["PASSAGE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }
    /// The Applications folder; PASSAGE_APPLICATIONS_DIR is for testing Move for Me only.
    static var applications: URL {
        ProcessInfo.processInfo.environment["PASSAGE_APPLICATIONS_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: "/Applications")
    }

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
    static var inApplications: Bool { Bundle.main.bundlePath.hasPrefix(applications.path + "/") }

    static func backup(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let b = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".passage-backup")
        try? FileManager.default.removeItem(at: b)
        try? FileManager.default.copyItem(at: url, to: b)
    }

    // MARK: Claude Desktop (JSON)

    /// The program the Claude Desktop entry starts, or nil when there is no entry.
    static func claudeCommand(at url: URL = claudeConfig) -> String? {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["mcpServers"] as? [String: Any], let p = s["passage"] as? [String: Any] else { return nil }
        return p["command"] as? String ?? ""
    }

    /// The program the [mcp_servers.passage] table starts, or nil when there is no table.
    static func codexCommand(at url: URL = codexConfig) -> String? {
        guard codexInstalled(at: url), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var inside = false
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { inside = t == "[mcp_servers.passage]"; continue }
            if inside, t.hasPrefix("command"), let eq = t.firstIndex(of: "=") {
                var v = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
                return v.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
        }
        return ""
    }

    /// Whether an entry starts this copy of Passage. An entry left by another copy (a build folder, an old download)
    /// still counts as "added" but does not work with this one.
    static func pointsHere(_ cmd: String?) -> Bool {
        guard let cmd else { return false }
        return URL(fileURLWithPath: cmd).resolvingSymlinksInPath().path == URL(fileURLWithPath: command).resolvingSymlinksInPath().path
    }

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
    @State private var message = ""
    @State private var tick = 0

    var body: some View {
        let _ = tick
        SwiftUI.Section("Use Passage inside Claude or ChatGPT") {
            Text("Claude Desktop and the ChatGPT app can call Passage as a tool (MCP). You ask in Claude or ChatGPT with your own plan; it searches your library here and quotes only what Passage returns, with page and APA citation. Only the passages a tool returns are sent to that app.")
                .font(.caption).foregroundStyle(.secondary)
            if !MCPInstall.inApplications {
                HStack {
                    Label("Move Passage to the Applications folder first, so the setting keeps working.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                    Button("Move for Me") { AppMover.moveToApplications() }.controlSize(.small)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                card("Claude Desktop", "Uses your Claude plan.", "bubble.left.and.text.bubble.right", installed: MCPInstall.claudeInstalled(),
                     here: MCPInstall.pointsHere(MCPInstall.claudeCommand()),
                     add: { try MCPInstall.addToClaude() }, remove: { try MCPInstall.removeFromClaude() },
                     after: "Restart Claude Desktop. Passage appears under the tools (search and tools menu).")
                card("ChatGPT app and Codex", "Uses your ChatGPT plan.", "terminal", installed: MCPInstall.codexInstalled(),
                     here: MCPInstall.pointsHere(MCPInstall.codexCommand()),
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
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }

    func card(_ title: String, _ subtitle: String, _ icon: String, installed: Bool, here: Bool,
              add: @escaping () throws -> Void, remove: @escaping () throws -> Void, after: String) -> some View {
        OptionCard(icon: icon, title: title, subtitle: subtitle, done: installed && here, minHeight: 108) {
            if installed && !here {
                Text("Points to another copy of Passage.").font(.caption).foregroundStyle(.orange)
            } else {
                Text(installed ? "Passage is added." : "Not added.").font(.caption).foregroundStyle(installed ? Appearance.shared.success : .secondary)
            }
            HStack {
                if installed && !here {
                    Button("Update") { run(add, "\(title) now starts this copy of Passage. \(after) A backup of the old settings file was kept next to it.") }
                    Button("Remove") { run(remove, "Removed from \(title).") }
                } else if installed {
                    Button("Remove") { run(remove, "Removed from \(title).") }
                } else {
                    Button("Add Passage") { run(add, "Added to \(title). \(after) A backup of the old settings file was kept next to it.") }
                }
            }
            .controlSize(.small).padding(.top, 2)
        }
    }

    func run(_ f: () throws -> Void, _ ok: String) {
        do { try f(); message = ok } catch { message = error.localizedDescription }
        tick += 1
    }
}

/// "Move for me": copies Passage into /Applications, opens that copy and moves this one to the Trash, the way
/// LetsMove does it (audit 0.6.0, E4). Never asks for a password: when /Applications is not writable for this
/// account it says so and shows both folders in Finder. An existing Passage there is replaced only after asking.
enum AppMover {
    enum Outcome: Equatable { case moved(URL), needsAdmin, failed(String) }

    /// Copies `app` into `folder`, replacing an older copy (moved to the Trash, so it can be recovered).
    static func copy(_ app: URL, into folder: URL) -> Outcome {
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: folder.path) else { return .needsAdmin }
        let target = folder.appendingPathComponent(app.lastPathComponent)
        guard target.standardizedFileURL != app.standardizedFileURL else { return .moved(target) }
        let staging = folder.appendingPathComponent(".\(app.lastPathComponent).moving-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: app, to: staging)
            if fm.fileExists(atPath: target.path) { try fm.trashItem(at: target, resultingItemURL: nil) }
            try fm.moveItem(at: staging, to: target)
            return .moved(target)
        } catch {
            try? fm.removeItem(at: staging)
            return .failed(error.localizedDescription)
        }
    }

    @MainActor static func moveToApplications() {
        let app = Bundle.main.bundleURL
        let folder = MCPInstall.applications
        let existing = folder.appendingPathComponent(app.lastPathComponent)
        if FileManager.default.fileExists(atPath: existing.path) {
            let old = Bundle(url: existing)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "another version"
            let a = NSAlert()
            a.messageText = "Replace Passage \(old) in Applications?"
            a.informativeText = "The copy in Applications goes to the Trash, so you can get it back. Your library, drafts and settings are not touched."
            a.addButton(withTitle: "Replace"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        switch copy(app, into: folder) {
        case .moved(let target):
            let translocated = app.path.contains("/AppTranslocation/")
            let cfg = NSWorkspace.OpenConfiguration(); cfg.createsNewApplicationInstance = true
            cfg.environment = ProcessInfo.processInfo.environment   // keeps test folders when testing
            NSWorkspace.shared.openApplication(at: target, configuration: cfg) { _, error in
                DispatchQueue.main.async {
                    if let error { NSAlert(error: error).runModal(); return }
                    // a translocated copy is a read-only mirror; the real download stays where it is
                    if !translocated { try? FileManager.default.trashItem(at: app, resultingItemURL: nil) }
                    NSApp.terminate(nil)
                }
            }
        case .needsAdmin:
            let a = NSAlert()
            a.messageText = "Drag Passage into Applications"
            a.informativeText = "This account can't add apps to the Applications folder on its own. Drag Passage there in Finder; macOS asks for an administrator's password."
            a.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([app, folder])
        case .failed(let why):
            let a = NSAlert(); a.messageText = "Passage could not be moved"; a.informativeText = why; a.runModal()
        }
    }
}
