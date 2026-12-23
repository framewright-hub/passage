import AppKit
import PDFKit
let doc = PDFDocument()
let v=NSView(frame:NSRect(x:0,y:0,width:650,height:400))
let lines=["Passage • próbka numer 73824", "Zażółć gęślą jaźń. Gdańsk i Łódź mają wspólny cel.", "The reference number for the paid invoice is 47083 and the", "shipment was collected on the tenth day of June this year.", "Miasto                 Ilość               Kwota", "Gdańsk                 217                148,35", "Łódź                    341                724,99"]
func draw(){
 NSColor.white.setFill(); NSBezierPath(rect:v.bounds).fill()
 for (i,s) in lines.enumerated(){(s as NSString).draw(at:NSPoint(x:20,y:340-i*45),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:16,weight:.regular),.foregroundColor:NSColor.black])}
}
class TextView:NSView { override func draw(_ dirtyRect:NSRect){drawText()} }
func drawText(){draw()}
let tv=TextView(frame:v.bounds)
let page=PDFDocument(data:tv.dataWithPDF(inside:tv.bounds))!.page(at:0)!
doc.insert(page,at:0)
let img=NSImage(size:v.bounds.size)
img.lockFocus();draw();img.unlockFocus()
doc.insert(PDFPage(image:img)!,at:1)
_ = doc.write(to:URL(fileURLWithPath:"mixed.pdf"))
