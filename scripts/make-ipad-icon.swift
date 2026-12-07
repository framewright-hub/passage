import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// swift scripts/make-ipad-icon.swift design/brand/set-2/dock-icon-1024.png \
//   Apps/iPad/PassageMobile/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
// Turns the macOS dock icon (824 px body on a 1024 canvas, transparent margin) into an iOS icon:
// the body scaled to fill 1024 x 1024, no alpha. iOS applies its own rounded mask.
let src = CommandLine.arguments[1], out = CommandLine.arguments[2]
let img = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: src) as CFURL, nil)!, 0, nil)!
let body = img.cropping(to: CGRect(x: 100, y: 100, width: 824, height: 824))!
let n = 1024
let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(CGColor(srgbRed: 86/255, green: 93/255, blue: 144/255, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
ctx.interpolationQuality = .high
ctx.draw(body, in: CGRect(x: 0, y: 0, width: n, height: n))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote", out)
