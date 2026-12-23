import Foundation
import PDFKit
let file=URL(fileURLWithPath:CommandLine.arguments[1])
let doc=PDFDocument(url:file)!
let pg=doc.page(at:1)!
let key=OCRia.fingerprint(pg)!
precondition(!FileManager.default.fileExists(atPath:OCRia.file(file,1).path))
defer {try? FileManager.default.removeItem(at:OCRia.file(file,1))}
try OCRia.save(.init(fingerprint:key,text:"Gdańsk test poprawki na tej stronie. Numer testowy 534781.",engine:"Manual"),file,1)
let other=doc.page(at:0)!
precondition(OCRia.saved(file,1,other)==nil)
let same=PDFDocument(url:file)!
precondition(OCRia.saved(file,1,same.page(at:1)!) != nil)
let r=Extract.pdf(at:file)!
precondition(r.engines[1]=="reviewed/Manual")
precondition(r.chunks.contains{$0.text.contains("534781")})
print("OK review, page fingerprint, edited extraction")
