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

    final class Coordinator { var key = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = .secondarySystemBackground
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url); context.coordinator.key = "" }
        // mark and scroll only when the passage changes, not on every refresh of the view (a toast, a copy)
        let key = "\(url.path)|\(pageIndex ?? -1)|\(passage?.prefix(60) ?? "")"
        guard key != context.coordinator.key else { return }
        context.coordinator.key = key
        PDFMarking.show(passage: passage, pageIndex: pageIndex, in: v)
    }
}


/// The draft's Markdown in a plain text view: undo, spelling, hardware keyboard, insertion at the cursor.
/// Smart quotes and dashes are off, so Pandoc citations and the quotes the check compares stay as typed.
struct DraftTextView: UIViewRepresentable {
    @ObservedObject var drafts: MobileDrafts
    let fontSize: CGFloat
    let background: UIColor
    let foreground: UIColor

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DraftTextView
        init(_ p: DraftTextView) { parent = p }
        func textViewDidChange(_ v: UITextView) { if parent.drafts.text != v.text { parent.drafts.text = v.text } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.delegate = context.coordinator
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.autocorrectionType = .default
        v.spellCheckingType = .yes
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.textContainerInset = UIEdgeInsets(top: 16, left: 14, bottom: 40, right: 14)
        v.text = drafts.text
        v.accessibilityLabel = "Draft text"
        let d = drafts
        func range(_ r: NSRange) -> UITextRange? {
            guard let a = v.position(from: v.beginningOfDocument, offset: r.location),
                  let b = v.position(from: a, offset: r.length) else { return nil }
            return v.textRange(from: a, to: b)
        }
        d.insertAtCursor = { [weak v] s in
            guard let v else { d.text += s; return }
            // a citation never goes inside another one (with a selection, the selection is replaced as typed)
            var sel = v.selectedRange
            if sel.length == 0, s.hasPrefix("[@") || s.contains(" [@") {
                sel.location = DraftText.insertionPoint(in: v.text, at: sel.location)
            }
            guard let r = range(sel) else { d.text += s; return }
            v.replace(r, withText: s)
            if d.text != v.text { d.text = v.text }
        }
        d.selectInEditor = { [weak v] r in
            guard let v, NSMaxRange(r) <= (v.text as NSString).length else { return }
            v.becomeFirstResponder()
            v.selectedRange = r
            v.scrollRangeToVisible(r)
        }
        d.wrapSelection = { [weak v] before, after, sample in
            guard let v, let r = range(v.selectedRange) else { d.text += before + sample + after; return }
            let sel = (v.text as NSString).substring(with: v.selectedRange)
            let inner = sel.isEmpty ? sample : sel
            let start = v.selectedRange.location
            v.replace(r, withText: before + inner + after)
            v.selectedRange = NSRange(location: start + (before as NSString).length, length: (inner as NSString).length)
            if d.text != v.text { d.text = v.text }
        }
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.parent = self
        if v.text != drafts.text { v.text = drafts.text }
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if v.font != font { v.font = font }
        v.backgroundColor = background
        v.textColor = foreground
    }
}

/// The share sheet for an exported file.
struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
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


struct DraftTextView: NSViewRepresentable {
    @ObservedObject var drafts: MobileDrafts
    let fontSize: CGFloat
    let background: NSColor
    let foreground: NSColor
    func makeNSView(context: Context) -> NSTextView { NSTextView() }
    func updateNSView(_ v: NSTextView, context: Context) { if v.string != drafts.text { v.string = drafts.text } }
}

struct ActivityView: View {
    let url: URL
    var body: some View { Text(url.lastPathComponent) }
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
        DispatchQueue.main.async { v.go(to: sel) }
    }

    /// The passage on that page, found the way the Mac app finds it (PassageLocator: line-end hyphens joined,
    /// spacing collapsed), because PDFKit's findString does not match across line breaks.
    static func find(_ passage: String, on page: PDFPage, in doc: PDFDocument) -> PDFSelection? {
        PassageLocator.selection(on: page, for: passage)
    }
}

enum PlatformHighlight {
    #if os(iOS)
    static let color = UIColor(red: 0.969, green: 0.878, blue: 0.541, alpha: 0.6)
    #else
    static let color = NSColor(srgbRed: 0.969, green: 0.878, blue: 0.541, alpha: 0.6)
    #endif
}
