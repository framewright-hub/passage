import PDFKit
import AppKit
let src = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
let out = PDFDocument()
for (i, pi) in [0, 1, 2].enumerated() {
  let p = src.page(at: pi)!
  let box = p.bounds(for: .mediaBox)
  let s: CGFloat = 150.0 / 72.0      // 150 dpi, a typical library scan
  let img = p.thumbnail(of: NSSize(width: box.width * s, height: box.height * s), for: .mediaBox)
  // slight grey tint and rotation as from a flatbed scanner
  let canvas = NSImage(size: img.size)
  canvas.lockFocus()
  NSColor(white: 0.93, alpha: 1).setFill(); NSRect(origin: .zero, size: img.size).fill()
  let t = NSAffineTransform(); t.translateX(by: img.size.width/2, yBy: img.size.height/2); t.rotate(byDegrees: 0.7); t.translateX(by: -img.size.width/2, yBy: -img.size.height/2); t.concat()
  img.draw(in: NSRect(origin: .zero, size: img.size), from: .zero, operation: .multiply, fraction: 1)
  canvas.unlockFocus()
  out.insert(PDFPage(image: canvas)!, at: i)
}
out.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
let check = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[2]))!
print("pages:", check.pageCount, "text layer chars:", (0..<check.pageCount).map { check.page(at: $0)?.string?.count ?? 0 })
