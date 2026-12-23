#!/bin/zsh -f
set -euo pipefail
cd "$(dirname "$0")/.."
tmpdir="$(mktemp -d)"
trap 'rm -f "$tmpdir/test.swift"; rmdir "$tmpdir"' EXIT
sed '/^private struct ChapterPreview/,$d' Sources/passage/ChapterMap.swift > "$tmpdir/test.swift"
cat >> "$tmpdir/test.swift" <<'SWIFT'
let d=PDFDocument()
for i in 0..<18 { d.insert(PDFPage(),at:i) }
assert(ChapterLink.sections(d).map{$0.page} == [0,5,10,15])
let root=PDFOutline()
let a=PDFOutline()
a.label="Test"
a.destination=PDFDestination(page:d.page(at:2)!,at:.zero)
let b=PDFOutline()
b.label="Nested"
b.destination=PDFDestination(page:d.page(at:10)!,at:.zero)
a.insertChild(b,at:0)
root.insertChild(a,at:0)
d.outlineRoot=root
let links=ChapterLink.sections(d)
assert(links.count==2 && links[1].depth==1 && links[1].page==10)
print("OK nested and fallback")
SWIFT
swift "$tmpdir/test.swift"
