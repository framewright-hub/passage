import SwiftUI
import PDFKit

// The only file with UIKit. On macOS it has stand-ins so the rest of the iPad app can be typechecked with
// Command Line Tools (scripts/check-ipad.sh); the stand-ins are never shipped.

#if os(iOS)
import UIKit

enum Pasteboard {
    static func put(_ s: String) { UIPasteboard.general.string = s }
}

/// A PDF page with the passage marked, scrolled into view.
struct PDFPageView: UIViewRepresentable {
    let url: URL
    let pageIndex: Int?
    let passage: String?

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = .secondarySystemBackground
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
        PDFMarking.show(passage: passage, pageIndex: pageIndex, in: v)
    }
}

extension View {
    /// The navigation bar title stays small on iPad: the column headers carry the title.
    func inlineTitle() -> some View { navigationBarTitleDisplayMode(.inline) }
}
#else
import AppKit

enum Pasteboard {
    static func put(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
}

struct PDFPageView: NSViewRepresentable {
    let url: URL
    let pageIndex: Int?
    let passage: String?
    func makeNSView(context: Context) -> PDFView { PDFView() }
    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
        PDFMarking.show(passage: passage, pageIndex: pageIndex, in: v)
    }
}

extension View {
    func inlineTitle() -> some View { self }
}
#endif

/// Marks the passage on its page and scrolls to it. Shared by both stand-ins.
enum PDFMarking {
    static func show(passage: String?, pageIndex: Int?, in v: PDFView) {
        guard let doc = v.document, let i = pageIndex, i >= 0, i < doc.pageCount, let page = doc.page(at: i) else { return }
        v.highlightedSelections = nil
        guard let passage, let sel = find(passage, on: page, in: doc) else { v.go(to: page); return }
        sel.color = PlatformHighlight.color
        v.highlightedSelections = [sel]
        v.go(to: sel)
    }

    /// The passage's text on that page. Passages join hyphenated words and white space, so the search uses the
    /// first eight words, which almost always survive as they are.
    static func find(_ passage: String, on page: PDFPage, in doc: PDFDocument) -> PDFSelection? {
        let words = passage.split(whereSeparator: { $0.isWhitespace }).prefix(8).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let hits = doc.findString(words, withOptions: [.caseInsensitive])
        return hits.first { $0.pages.contains(page) }
    }
}

enum PlatformHighlight {
    #if os(iOS)
    static let color = UIColor(red: 0.969, green: 0.878, blue: 0.541, alpha: 0.6)
    #else
    static let color = NSColor(srgbRed: 0.969, green: 0.878, blue: 0.541, alpha: 0.6)
    #endif
}
