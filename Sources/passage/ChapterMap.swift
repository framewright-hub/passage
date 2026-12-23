import SwiftUI
import PDFKit

struct ChapterLink: Identifiable {
    let title: String
    let page: Int
    let depth: Int
    let id: Int
    static func sections(_ pdf: PDFDocument) -> [ChapterLink] {
        var links = [ChapterLink]()
        var visited = Set<ObjectIdentifier>()
        func visit(_ item: PDFOutline, _ level: Int) {
            guard level < 32, visited.count < 10000, visited.insert(ObjectIdentifier(item)).inserted else { return }
            if level > 0, let p = (item.destination ?? (item.action as? PDFActionGoTo)?.destination)?.page {
                let n = pdf.index(for: p)
                if n >= 0 && n < pdf.pageCount {
                    links.append(.init(title: item.label ?? "Page \(n+1)", page:n, depth:level-1,id:links.count))
                }
            }
            for i in 0..<min(10000,item.numberOfChildren) {
                if let child = item.child(at:i) {visit(child,level+1)}
            }
        }
        if let root = pdf.outlineRoot {visit(root,0)}
        if links.isEmpty {
            let step = max(pdf.pageCount <= 15 ? 1 : 5, (pdf.pageCount+249)/250)
            for i in stride(from:0,to:pdf.pageCount,by:step) {
                let label = step == 1 ? "Page \(i+1)" : "Pages \(i+1) to \(min(pdf.pageCount,i+step))"
                links.append(.init(title:label,page:i,depth:0,id:links.count))
            }
        }
        return links
    }
}
private struct ChapterPreview: NSViewRepresentable {
    let pdf: PDFDocument
    let index: Int
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePageContinuous
        v.document = pdf
        v.autoScales = true
        return v
    }
    func updateNSView(_ v: PDFView,context:Context) {
        if let p = pdf.page(at:index),v.currentPage !== p {v.go(to:p)}
    }
}
struct ChapterMap: View {
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var links = [ChapterLink]()
    @State private var query = ""
    @State private var selected: Int? = 0
    let url: URL
    var body: some View {
        VStack {
            HStack {
                Text(url.lastPathComponent).font(.headline).lineLimit(1)
                Spacer()
                Button("Done") {dismiss()}.keyboardShortcut(.cancelAction)
            }
            if let pdf = document, !links.isEmpty {
                HSplitView {
                    VStack(alignment:.leading) {
                        Text("Chapter map · \(pdf.pageCount) pages").font(.headline)
                        Text("PDF bookmarks when available, otherwise page ranges.").font(.caption).foregroundStyle(.secondary)
                        TextField("Filter sections",text:$query)
                        List(selection:$selected) {
                            ForEach(links.filter {query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)}) { item in
                                HStack {
                                    Image(systemName:item.depth == 0 ? "bookmark" : "arrow.turn.down.right")
                                    Text(item.title).lineLimit(2)
                                    Spacer()
                                    Text("\(item.page+1)").monospacedDigit().foregroundStyle(.secondary)
                                }.padding(.leading,CGFloat(min(item.depth,5)*10)).tag(item.id)
                            }
                        }
                    }.frame(minWidth:235, idealWidth:290)
                    ChapterPreview(pdf:pdf,index:links.first(where:{$0.id == selected})?.page ?? 0).frame(minWidth:460)
                }
            } else {
                ContentUnavailableView("Unable to read PDF",systemImage:"doc",description:Text("Choose an unlocked document with pages."))
            }
        }.padding().frame(width:880,height:600).onAppear {
            if let pdf = PDFDocument(url:url), !pdf.isLocked {
                document = pdf
                links = ChapterLink.sections(pdf)
            }
        }
    }
}
