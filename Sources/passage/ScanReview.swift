import AppKit
import PDFKit
import SwiftUI

struct ScanReview: View {
    let url:URL
    @ObservedObject var lib:Library
    @Environment(\.dismiss) var dismiss
    @State private var number=1
    @State private var count=1
    @State private var preview:NSImage?
    @State private var text=""
    @State private var original=""
    @State private var engine=""
    @State private var fingerprint=""
    @State private var status=""
    @State private var busy=false
    @State private var hasReview=false
    @State private var awaiting=false

    var body:some View {
        VStack(spacing:14) {
            HStack {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.headline)
                Spacer()
                Stepper("Page \(number) of \(count)",value:$number,in:1...max(1,count))
                    .fixedSize().disabled(busy || text != original)
                    .onChange(of:number) { _,_ in load("Auto") }
            }
            HSplitView {
                if let preview { Image(nsImage:preview).resizable().scaledToFit().frame(minWidth:250,maxWidth:.infinity,maxHeight:.infinity) }
                VStack(alignment:.leading) {
                    HStack {
                        Text(engine).font(.headline)
                        Spacer()
                        ForEach(["PDF","Vision","OCRia"],id:\.self) { mode in
                            Button(mode) { load(mode) }.disabled(busy || text != original || (mode=="OCRia" && !OCRia.available))
                        }
                    }
                    TextEditor(text:$text).font(.body).disabled(busy || fingerprint.isEmpty)
                    Text("Check names and numbers against the page. A saved correction replaces the page text for search only. The PDF stays unchanged.").font(.caption)
                }.frame(minWidth:310).padding(.leading,8)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(status).font(.caption)
                Spacer()
                Button("Discard edits") { text=original }.disabled(busy || text==original)
                Button("Remove correction") { awaiting=true }.disabled(!hasReview || busy || lib.indexing)
                    .confirmationDialog("Remove this page’s saved correction?",isPresented:$awaiting) {
                        Button("Remove",role:.destructive) { save(remove:true) }
                    }
                Button("Save and update") { save(remove:false) }
                    .disabled(busy || lib.indexing || fingerprint.isEmpty || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Button("Done") { dismiss() }.disabled(text != original)
            }
        }.padding(20).frame(minWidth:750,idealWidth:970,minHeight:520,idealHeight:680)
        .onAppear {load("Auto")}.interactiveDismissDisabled(text != original)
    }
    private func load(_ mode:String) {
        busy=true;status="Reading locally…";fingerprint="";preview=nil;text="";original="";engine="";hasReview=false
        let n=number-1, source=url
        DispatchQueue.global(qos:.userInitiated).async {
            guard let doc=PDFDocument(url:source), let page=doc.page(at:n),let key=OCRia.fingerprint(page) else {
                DispatchQueue.main.async {status="Unable to open this page. Check PDF permissions.";busy=false}
                return
            }
            let saved=OCRia.saved(source,n,page)
            let image=page.thumbnail(of:NSSize(width:1300,height:1600),for:.mediaBox)
            let native=page.string ?? ""
            let pages=doc.pageCount
            let result:(String,String)
            if mode=="Auto",let saved {result=(saved.text,saved.engine)}
            else if mode=="PDF" || (mode=="Auto" && !Extract.needsOCR(page)) {result=(native,"PDF")}
            else if mode != "Vision",let o=OCRia.scan(source,index:n) {result=(o,"OCRia")}
            else if let cg=Extract.render(page) {result=(Extract.recognize(cg),mode=="Vision" ? "Vision":"Vision fallback")}
            else {result=(native,"PDF fallback")}
            DispatchQueue.main.async {
                count=pages;preview=image;fingerprint=key;text=result.0;original=result.0;engine=result.1
                hasReview=saved != nil;status=result.0.isEmpty ? "No text. Try another reader." : (saved != nil ? "Correction on file":"Review before saving.")
                busy=false
            }
        }
    }
    private func save(remove:Bool) {
        let i=number-1
        do {
            guard let p=PDFDocument(url:url)?.page(at:i), OCRia.fingerprint(p)==fingerprint else {status="Source changed. Reopen this PDF.";return}
            if remove { try FileManager.default.removeItem(at:OCRia.file(url,i));load("Auto") }
            else {
                try OCRia.save(.init(fingerprint:fingerprint,text:text,engine:engine),url,i)
                original=text;hasReview=true;status="Saved locally. Only library documents are indexed."
            }
            lib.startIndexing()
        } catch {status=error.localizedDescription}
    }
}
