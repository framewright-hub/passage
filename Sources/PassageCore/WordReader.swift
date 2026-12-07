import Foundation
import Compression

/// Passage's own reader for Word (.docx) and OpenDocument (.odt) notes, for platforms whose text system cannot
/// read them (iPadOS). Both formats are a ZIP archive with the text in one XML file; the reader takes the paragraphs
/// of the body in order, one per line, the same text macOS's own reader gives (checked by the iPad smoke test).
/// Footnotes, comments, headers, deleted tracked changes and field codes are left out.
enum WordReader {
    /// Largest archive and largest unpacked XML Passage reads; a notes file is far smaller.
    static let maxArchive = 200 << 20, maxXML = 64 << 20

    static func text(at url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard ext == "docx" || ext == "odt",
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxArchive,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return text(docx: ext == "docx", archive: data)
    }

    static func text(docx: Bool, archive: Data) -> String? {
        guard let xml = Zip.entry(docx ? "word/document.xml" : "content.xml", in: archive) else { return nil }
        let reader = BodyReader(docx: docx)
        let parser = XMLParser(data: xml)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.paragraphs.joined(separator: "\n")
    }

    /// Collects the body's paragraphs from WordprocessingML (`w:`) or OpenDocument (`text:`) XML.
    private final class BodyReader: NSObject, XMLParserDelegate {
        let docx: Bool
        var paragraphs: [String] = []
        private var current = ""
        private var depth = 0          // paragraphs open (text boxes nest them)
        private var inText = false     // inside w:t
        private var skip = 0           // inside something left out

        init(docx: Bool) { self.docx = docx }

        private var skipped: Set<String> {
            docx ? ["w:delText", "w:instrText", "mc:Fallback", "w:footnoteReference", "w:commentReference"]
                 : ["text:note", "office:annotation", "text:tracked-changes"]
        }
        private var paragraph: Set<String> { docx ? ["w:p"] : ["text:p", "text:h"] }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if skipped.contains(name) { skip += 1; return }
            guard skip == 0 else { return }
            if paragraph.contains(name) {
                if depth > 0 { endParagraph() }   // a paragraph inside a text box ends the one around it
                depth += 1; return
            }
            if docx {
                switch name {
                case "w:t": inText = true
                case "w:tab", "w:ptab": current += "\t"
                case "w:br", "w:cr": current += "\n"
                case "w:noBreakHyphen": current += "-"
                default: break
                }
            } else {
                switch name {
                case "text:s": current += String(repeating: " ", count: max(1, Int(attributes["text:c"] ?? "1") ?? 1))
                case "text:tab": current += "\t"
                case "text:line-break": current += "\n"
                default: break
                }
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if skipped.contains(name) { skip = max(0, skip - 1); return }
            guard skip == 0 else { return }
            if paragraph.contains(name) { endParagraph(); depth = max(0, depth - 1) }
            else if name == "w:t" { inText = false }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard skip == 0, depth > 0 else { return }
            // OpenDocument keeps text directly in the paragraph and its spans; Word only inside w:t.
            if docx ? inText : true { current += string }
        }

        private func endParagraph() { paragraphs.append(current); current = "" }
    }
}

/// Reads one file out of a ZIP archive (stored or deflated, no ZIP64, no encryption).
enum Zip {
    static func entry(_ path: String, in data: Data) -> Data? {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { i + 2 <= b.count ? Int(b[i]) | Int(b[i+1]) << 8 : -1 }
        func u32(_ i: Int) -> Int { i + 4 <= b.count ? Int(b[i]) | Int(b[i+1]) << 8 | Int(b[i+2]) << 16 | Int(b[i+3]) << 24 : -1 }
        // end of central directory: the last 22 bytes plus a comment of up to 64 KB
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 22 - 0xFFFF) {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        guard count > 0, p >= 0 else { return nil }
        for _ in 0..<count {
            guard u32(p) == 0x02014b50 else { return nil }
            let flags = u16(p + 8), method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32), local = u32(p + 42)
            guard nlen >= 0, p + 46 + nlen <= b.count else { return nil }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            if name == path {
                guard flags & 1 == 0, csize >= 0, usize >= 0, usize <= WordReader.maxXML,
                      csize != 0xFFFFFFFF, usize != 0xFFFFFFFF, u32(local) == 0x04034b50 else { return nil }
                let start = local + 30 + u16(local + 26) + u16(local + 28)
                guard start >= 0, start + csize <= b.count else { return nil }
                let packed = Array(b[start..<(start + csize)])
                switch method {
                case 0: return Data(packed)
                case 8: return inflate(packed, size: usize)
                default: return nil
                }
            }
            p += 46 + nlen + elen + clen
        }
        return nil
    }

    /// Raw DEFLATE (what ZIP stores) through Apple's Compression library.
    private static func inflate(_ src: [UInt8], size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var out = [UInt8](repeating: 0, count: size)
        let n = src.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { d in
                compression_decode_buffer(d.baseAddress!, size, s.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? Data(out) : nil
    }
}
