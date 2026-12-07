import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// A paper as a Word document (Office Open XML), written by Passage itself so iPadOS, which has no
/// Word writer, gets the same document as the PDF: the text comes from `Manuscript.attributed`, so
/// title page, headings, block quotes, lists, page breaks and the reference list match the PDF.
/// Times New Roman 12, double spacing, US Letter with 1 inch margins and the page number top right
/// (APA 7, 2.18 to 2.24).
enum WordWriter {
    static func docx(_ text: String, refs: [String: RefMeta]) -> (data: Data, problems: [String]) {
        let (attr, problems) = Manuscript.attributed(text, refs: refs)
        let title = Manuscript.parse(text).meta["title"]
        let parts: [(String, String)] = [
            ("[Content_Types].xml", contentTypes),
            ("_rels/.rels", packageRels),
            ("docProps/core.xml", core(title: title)),
            ("word/_rels/document.xml.rels", documentRels),
            ("word/document.xml", document(attr)),
            ("word/styles.xml", styles),
            ("word/settings.xml", settings),
            ("word/header1.xml", header),
        ]
        return (ZipWriter.archive(parts.map { ($0.0, Data($0.1.utf8)) }), problems)
    }

    // MARK: body

    static func document(_ attr: NSAttributedString) -> String {
        let s = attr.string as NSString
        var body = ""
        var start = 0
        var breakBefore = false
        func paragraph(_ r: NSRange, styleAt: Int) {
            let style = styleAt < attr.length ? attr.attribute(.paragraphStyle, at: styleAt, effectiveRange: nil) as? NSParagraphStyle : nil
            body += "<w:p>" + properties(style, breakBefore: breakBefore) + runs(attr, r) + "</w:p>"
            breakBefore = false
        }
        for i in 0...s.length {
            let c: unichar? = i < s.length ? s.character(at: i) : nil
            guard c == nil || c == 0x0A || c == 0x0C else { continue }
            let r = NSRange(location: start, length: i - start)
            if c == 0x0A { paragraph(r, styleAt: r.length > 0 ? r.location : i) }
            else if r.length > 0 { paragraph(r, styleAt: r.location) }
            if c == 0x0C { breakBefore = true }   // the next paragraph starts a new page
            start = i + 1
        }
        let section = #"<w:sectPr><w:headerReference w:type="default" r:id="rIdHeader1"/><w:pgSz w:w="12240" w:h="15840"/>"#
            + #"<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>"#
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" "#
            + #"xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>"#
            + body + section + "</w:body></w:document>"
    }

    /// twips (1/20 point)
    private static func tw(_ points: CGFloat) -> Int { Int((points * 20).rounded()) }

    /// Paragraph properties in the order the schema asks for: page break, tabs, spacing, indent, alignment.
    static func properties(_ p: NSParagraphStyle?, breakBefore: Bool) -> String {
        var x = "<w:pPr>"
        if breakBefore { x += "<w:pageBreakBefore/>" }
        if let tabs = p?.tabStops, !tabs.isEmpty {
            x += "<w:tabs>" + tabs.map { #"<w:tab w:val="left" w:pos="\#(tw($0.location))"/>"# }.joined() + "</w:tabs>"
        }
        let multiple = (p?.lineHeightMultiple ?? 0) > 0 ? p!.lineHeightMultiple : 2
        x += #"<w:spacing w:before="0" w:after="0" w:line="\#(Int(240 * multiple))" w:lineRule="auto"/>"#
        let head = p?.headIndent ?? 0, first = p?.firstLineHeadIndent ?? 0
        if head != 0 || first != 0 {
            x += #"<w:ind w:left="\#(tw(head))""#
            if first > head { x += #" w:firstLine="\#(tw(first - head))""# }
            if first < head { x += #" w:hanging="\#(tw(head - first))""# }
            x += "/>"
        }
        switch p?.alignment {
        case .center?: x += #"<w:jc w:val="center"/>"#
        case .right?: x += #"<w:jc w:val="right"/>"#
        case .justified?: x += #"<w:jc w:val="both"/>"#
        default: break
        }
        return x + "</w:pPr>"
    }

    static func runs(_ attr: NSAttributedString, _ r: NSRange) -> String {
        guard r.length > 0 else { return "" }
        var x = ""
        attr.enumerateAttribute(.font, in: r) { value, range, _ in
            let text = (attr.string as NSString).substring(with: range)
            var props = ""
            if let f = value as? PlatformFont {
                if Platform.isBold(f) { props += "<w:b/>" }
                if Platform.isItalic(f) { props += "<w:i/>" }
            }
            let pieces = text.components(separatedBy: "\t")
            var inner = ""
            for (i, piece) in pieces.enumerated() {
                if i > 0 { inner += "<w:tab/>" }
                if !piece.isEmpty { inner += #"<w:t xml:space="preserve">"# + escape(piece) + "</w:t>" }
            }
            x += "<w:r>" + (props.isEmpty ? "" : "<w:rPr>\(props)</w:rPr>") + inner + "</w:r>"
        }
        return x
    }

    /// XML text: the five markup characters escaped, characters XML 1.0 does not allow left out.
    static func escape(_ s: String) -> String {
        var out = ""
        out.unicodeScalars.reserveCapacity(s.unicodeScalars.count)
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                let v = u.value
                if v == 0x9 || v == 0xA || v == 0xD || (0x20...0xD7FF).contains(v) || (0xE000...0xFFFD).contains(v) || v >= 0x10000 {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out
    }

    // MARK: package parts

    static let contentTypes = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#
        + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
        + #"<Default Extension="xml" ContentType="application/xml"/>"#
        + #"<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>"#
        + #"<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>"#
        + #"<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>"#
        + #"<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>"#
        + #"<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>"#
        + "</Types>"

    static let packageRels = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
        + #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>"#
        + #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>"#
        + "</Relationships>"

    static let documentRels = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
        + #"<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>"#
        + #"<Relationship Id="rIdSettings" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>"#
        + #"<Relationship Id="rIdHeader1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>"#
        + "</Relationships>"

    /// Only the title: no author, dates or the app's name, so the file says nothing the student did not write.
    static func core(title: String?) -> String {
        #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" "#
            + #"xmlns:dc="http://purl.org/dc/elements/1.1/">"#
            + (title.map { "<dc:title>\(escape($0))</dc:title>" } ?? "")
            + "</cp:coreProperties>"
    }

    static let styles = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
        + #"<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Times New Roman" w:cs="Times New Roman"/>"#
        + #"<w:sz w:val="24"/><w:szCs w:val="24"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault>"#
        + #"<w:pPrDefault><w:pPr><w:spacing w:before="0" w:after="0" w:line="480" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>"#
        + #"<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>"#
        + "</w:styles>"

    /// Without a compatibility mode Word opens the file in "Compatibility Mode" (layout of Word 2007);
    /// 15 is the current mode, used by Word 2013 and later.
    static let settings = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
        + #"<w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat>"#
        + "</w:settings>"

    /// The page number, top right, on every page (APA 7, 2.18).
    static let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:pPr><w:jc w:val="right"/></w:pPr>"#
        + #"<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>"#
        + #"<w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>"#
        + "</w:p></w:hdr>"
}

/// Writes a ZIP archive with stored (uncompressed) entries: enough for a Word document, which needs its
/// `[Content_Types].xml` at the root (a folder zipped by the system puts the folder itself at the root).
enum ZipWriter {
    static func archive(_ entries: [(name: String, data: Data)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ v: UInt32, _ d: inout Data) { for s in [0, 8, 16, 24] { d.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
        let date = 0x21   // 1 January 1980: a fixed date, so the same paper gives the same file
        for e in entries {
            let name = Data(e.name.utf8), crc = crc32(e.data), size = UInt32(e.data.count), offset = UInt32(out.count)
            u32(0x04034b50, &out); u16(20, &out); u16(0x800, &out); u16(0, &out); u16(0, &out); u16(date, &out)
            u32(crc, &out); u32(size, &out); u32(size, &out); u16(name.count, &out); u16(0, &out)
            out.append(name); out.append(e.data)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0x800, &central); u16(0, &central)
            u16(0, &central); u16(date, &central); u32(crc, &central); u32(size, &central); u32(size, &central)
            u16(name.count, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(offset, &central); central.append(name)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(entries.count, &out); u16(entries.count, &out)
        u32(UInt32(central.count), &out); u32(cdOffset, &out); u16(0, &out)
        return out
    }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}
