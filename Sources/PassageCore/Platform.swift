import Foundation
import CoreGraphics

// The few places where the core needs a platform type. PassageCore builds for macOS (AppKit) and
// iPadOS (UIKit); everything else in this folder uses only Foundation, PDFKit, Vision, NaturalLanguage,
// Accelerate and SQLite, which both systems have. Keep AppKit and UIKit out of every other core file.

/// The version in the app bundle (CFBundleShortVersionString); "dev" for a build run outside a bundle.
let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"

#if canImport(AppKit)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformFontTraits = NSFontDescriptor.SymbolicTraits

enum Platform {
    static func font(_ f: PlatformFont, adding traits: PlatformFontTraits) -> PlatformFont {
        let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: d, size: f.pointSize) ?? f
    }

    static func isBold(_ f: PlatformFont) -> Bool { f.fontDescriptor.symbolicTraits.contains(.bold) }
    static func isItalic(_ f: PlatformFont) -> Bool { f.fontDescriptor.symbolicTraits.contains(.italic) }

    /// Runs `draw` with `ctx` as the current graphics context, so text drawing (layout managers,
    /// attributed strings) lands in it. `ctx` is already flipped to a top-left origin.
    static func drawing(in ctx: CGContext, _ draw: () -> Void) {
        let g = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Bookmarks to folders the user chose: security scoped on macOS (needed in the App Sandbox).
    static let bookmarkCreation: URL.BookmarkCreationOptions = .withSecurityScope
    static let bookmarkResolution: URL.BookmarkResolutionOptions = .withSecurityScope
    /// The device in plain words, for messages that say where something runs.
    static let deviceName = "Mac"
}
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformFontTraits = UIFontDescriptor.SymbolicTraits

extension UIFontDescriptor.SymbolicTraits {
    static let bold = UIFontDescriptor.SymbolicTraits.traitBold
    static let italic = UIFontDescriptor.SymbolicTraits.traitItalic
}

enum Platform {
    static func font(_ f: PlatformFont, adding traits: PlatformFontTraits) -> PlatformFont {
        guard let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(traits)) else { return f }
        return UIFont(descriptor: d, size: f.pointSize)
    }

    static func isBold(_ f: PlatformFont) -> Bool { f.fontDescriptor.symbolicTraits.contains(.traitBold) }
    static func isItalic(_ f: PlatformFont) -> Bool { f.fontDescriptor.symbolicTraits.contains(.traitItalic) }

    static func drawing(in ctx: CGContext, _ draw: () -> Void) {
        UIGraphicsPushContext(ctx)
        draw()
        UIGraphicsPopContext()
    }

    /// On iPadOS a bookmark to a folder from the document picker carries its access without an option.
    static let bookmarkCreation: URL.BookmarkCreationOptions = []
    static let bookmarkResolution: URL.BookmarkResolutionOptions = []
    static let deviceName = "iPad"
}
#endif

typealias PlatformParagraphStyle = NSParagraphStyle
extension Platform {
    static var paragraphKey: NSAttributedString.Key { .paragraphStyle }
    static var fontKey: NSAttributedString.Key { .font }
}
