#if os(macOS)
import Foundation

import CryptoKit
import PDFKit
enum OCRia {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PassageOCR")
    static let engine = root.appendingPathComponent("2.26.0")
    static var executable: String { engine.appendingPathComponent("env/bin/lit").path }
    static var available: Bool {
        #if APPSTORE
        return false
        #else
        return FileManager.default.isExecutableFile(atPath: executable) &&
            FileManager.default.fileExists(atPath: engine.appendingPathComponent(".cache/liteparse/models/ocria-nano/manifest.json").path)
        #endif
    }
    static func digest(_ data:Data) -> String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    static func id(_ url:URL) -> String { digest(Data(url.standardizedFileURL.path.utf8)) }
    static func folder(_ url:URL) -> URL { root.appendingPathComponent("Review").appendingPathComponent(id(url)) }
    static func file(_ url:URL,_ i:Int) -> URL { folder(url).appendingPathComponent("page-\(i).json") }
    struct Record:Codable { let fingerprint:String; let text:String; let engine:String }
    static func fingerprint(_ page:PDFPage) -> String? {
        guard let image = Extract.render(page),let data = image.dataProvider?.data else { return nil }
        return digest(data as Data)
    }
    static func saved(_ url:URL,_ i:Int,_ page:PDFPage) -> Record? {
        guard let data=try? Data(contentsOf:file(url,i)), let item=try? JSONDecoder().decode(Record.self,from:data),
              item.fingerprint == fingerprint(page) else {return nil}
        return item
    }
    static func save(_ item:Record,_ url:URL,_ i:Int) throws {
        try FileManager.default.createDirectory(at:folder(url),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(item).write(to:file(url,i),options:.atomic)
    }
    static func signature(_ url:URL) -> String {
        let f=folder(url)
        let rev=(try? f.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        return "3-\(Extract.useOCRia && available)-\(Extract.readTables)-\(rev)"
    }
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
            p.environment = ["HOME":engine.path,"HF_HUB_OFFLINE":"1","PATH":"/usr/bin:/bin","PYTHONNOUSERSITE":"1","TMPDIR":dir.path]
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
