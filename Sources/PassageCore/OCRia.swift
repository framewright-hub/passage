#if os(macOS)
import Foundation

/// Local macOS pilot. Only the installed CLI is executable, never document-provided paths.
enum OCRia {
    static let executable = "/Volumes/FW-EXT/AI/Passage-OCR/env/bin/lit"
    static var available: Bool { FileManager.default.isExecutableFile(atPath: executable) }
    static func scan(_ file: URL, index: Int) -> String? {
        guard available, file.isFileURL, file.pathExtension.lowercased() == "pdf", index >= 0 else { return nil }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            let out = dir.appendingPathComponent("page.md")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: executable)
            p.currentDirectoryURL = dir
            p.environment = ["HOME":fm.homeDirectoryForCurrentUser.path,"PATH":"/usr/bin:/bin","PYTHONNOUSERSITE":"1","TMPDIR":dir.path]
            p.arguments = ["parse",file.path,"--ocr-backend","ocria-nano","--target-pages",String(index+1),"--format","markdown","--no-links","-q","-o",out.path]
            p.standardInput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            let exit = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in exit.signal() }
            try p.run()
            if exit.wait(timeout:.now()+90) == .timedOut {
                if p.isRunning { p.terminate() }
                return nil
            }
            guard p.terminationStatus == 0 else { return nil }
            let raw = try String(contentsOf:out, encoding:.utf8)
            let text = raw.replacingOccurrences(of: #"(?m)^#{1,6} +"#, with:"",options:.regularExpression)
                .trimmingCharacters(in:.whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch { return nil }
    }
    static func tables(_ lines:inout [String]) -> [Tables.Table] {
        var kept:[String] = [], pending:[String] = []
        var result:[Tables.Table] = [], rows:[[String]] = []
        func flush() {
            defer { rows.removeAll(); pending.removeAll() }
            guard rows.count >= 3, rows[0].count > 1, rows.allSatisfy({ $0.count == rows[0].count }),
                  rows[1].allSatisfy({ $0.range(of:#"^:?-{3,}:?$"#,options:.regularExpression) != nil }) else { kept += pending; return }
            result.append(.init(caption:nil,rows:[rows[0]] + rows.dropFirst(2)))
        }
        for line in lines {
            let t = line.trimmingCharacters(in:.whitespaces)
            if t.hasPrefix("|"), t.hasSuffix("|"), t.count > 2 {
                pending.append(line)
                rows.append(t.dropFirst().dropLast().split(separator:"|",omittingEmptySubsequences:false).map{String($0).trimmingCharacters(in:.whitespaces)})
            } else { flush(); kept.append(line) }
        }
        flush()
        lines = kept
        return result
    }
}
#endif
