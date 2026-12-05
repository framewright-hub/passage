import SwiftUI
import AppKit
import PDFKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// A style for the window chrome: sidebar, columns and accent. Reading surfaces have their own setting,
/// so passages, notes, drafts and PDFs stay plain whatever the style.
struct Palette: Identifiable, Equatable {
    enum Group: String { case native = "Native", premium = "Premium" }
    let id: String
    let name: String
    let group: Group
    let dark: Bool
    let sidebar: Color
    let content: Color
    let card: Color
    let accent: Color
    /// A faint line drawing in the sidebar (premium styles).
    var pattern = false

    static func == (a: Palette, b: Palette) -> Bool { a.id == b.id }

    static let native = Palette(id: "native", name: "macOS", group: .native, dark: false,
                                sidebar: .clear, content: .clear, card: .clear, accent: .accentColor)

    static let premium: [Palette] = [
        Palette(id: "midnight-scholar", name: "Midnight Scholar", group: .premium, dark: true,
                sidebar: Color(hex: 0x0E1626), content: Color(hex: 0x142035), card: Color(hex: 0x1B2943),
                accent: Color(hex: 0xC9A45C), pattern: true),
        Palette(id: "sage-study", name: "Sage Study", group: .premium, dark: false,
                sidebar: Color(hex: 0xDCE5D8), content: Color(hex: 0xF1F4EE), card: Color(hex: 0xFFFFFF),
                accent: Color(hex: 0x4F7D55), pattern: true),
        Palette(id: "burgundy-library", name: "Burgundy Library", group: .premium, dark: true,
                sidebar: Color(hex: 0x260C15), content: Color(hex: 0x30131E), card: Color(hex: 0x3D1A27),
                accent: Color(hex: 0xE09AAA), pattern: true),
        Palette(id: "ocean-ink", name: "Ocean Ink", group: .premium, dark: true,
                sidebar: Color(hex: 0x0A1F2C), content: Color(hex: 0x0E2939), card: Color(hex: 0x143448),
                accent: Color(hex: 0x56B9CF), pattern: true),
    ]

    static let all: [Palette] = [native] + premium
}

/// A plain surface for reading: passages, notes, drafts and the PDF backdrop.
enum ReadingSurface: String, CaseIterable, Identifiable {
    case automatic, paper, sepia, snow, night
    var id: String { rawValue }
    var name: String { rawValue == "automatic" ? "Automatic" : rawValue.capitalized }
    /// nil = follow the system (window background and label colours)
    var colors: (bg: Color, text: Color, ns: (NSColor, NSColor))? {
        switch self {
        case .automatic: return nil
        case .paper: return (Color(hex: 0xFFFFFF), Color(hex: 0x1D1D1F), (NSColor(white: 1, alpha: 1), NSColor(white: 0.11, alpha: 1)))
        case .sepia: return (Color(hex: 0xF4ECD8), Color(hex: 0x3B2F22),
                             (NSColor(srgbRed: 0.957, green: 0.925, blue: 0.847, alpha: 1), NSColor(srgbRed: 0.231, green: 0.184, blue: 0.133, alpha: 1)))
        case .snow: return (Color(hex: 0xF6F8FB), Color(hex: 0x1E2A36),
                            (NSColor(srgbRed: 0.965, green: 0.973, blue: 0.984, alpha: 1), NSColor(srgbRed: 0.118, green: 0.165, blue: 0.212, alpha: 1)))
        case .night: return (Color(hex: 0x1C1E22), Color(hex: 0xD9DCE1),
                             (NSColor(srgbRed: 0.11, green: 0.118, blue: 0.133, alpha: 1), NSColor(srgbRed: 0.851, green: 0.863, blue: 0.882, alpha: 1)))
        }
    }
}

final class Appearance: ObservableObject {
    static let shared = Appearance()
    private let d = UserDefaults.standard

    /// "system", "light", "dark". Styles other than macOS bring their own.
    @Published var mode: String { didSet { d.set(mode, forKey: "look.mode"); apply() } }
    @Published var styleID: String { didSet { d.set(styleID, forKey: "look.style"); apply() } }
    @Published var textSize: Double { didSet { d.set(textSize, forKey: "look.textSize") } }
    @Published var surface: ReadingSurface { didSet { d.set(surface.rawValue, forKey: "look.surface") } }
    /// "compact", "comfortable", "airy"
    @Published var lineSpacing: String { didSet { d.set(lineSpacing, forKey: "look.lineSpacing") } }
    /// "system", "newyork", "georgia"
    @Published var readingFont: String { didSet { d.set(readingFont, forKey: "look.readingFont") } }
    @Published var compact: Bool { didSet { d.set(compact, forKey: "look.compact") } }

    private init() {
        mode = d.string(forKey: "look.mode") ?? "system"
        let saved = d.string(forKey: "look.style") ?? "native"
        // styles that no longer exist (the country styles were removed) fall back to macOS
        styleID = Palette.all.contains { $0.id == saved } ? saved : "native"
        textSize = d.object(forKey: "look.textSize") as? Double ?? 15
        surface = ReadingSurface(rawValue: d.string(forKey: "look.surface") ?? "") ?? .automatic
        lineSpacing = d.string(forKey: "look.lineSpacing") ?? "comfortable"
        readingFont = d.string(forKey: "look.readingFont") ?? "newyork"
        compact = d.bool(forKey: "look.compact")
    }

    var palette: Palette { Palette.all.first { $0.id == styleID } ?? .native }
    var styled: Bool { palette.group != .native }

    /// Window appearance: a style decides light or dark; the macOS style follows the user's choice.
    func apply() {
        if styled { NSApp?.appearance = NSAppearance(named: palette.dark ? .darkAqua : .aqua) }
        else {
            switch mode {
            case "light": NSApp?.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp?.appearance = NSAppearance(named: .darkAqua)
            default: NSApp?.appearance = nil
            }
        }
    }

    // MARK: type

    var scale: Double { textSize / 15 }
    func ui(_ size: Double, _ weight: Font.Weight = .regular) -> Font { .system(size: size * scale, weight: weight) }
    func reading(_ size: Double) -> Font {
        let s = size * scale
        switch readingFont {
        case "system": return .system(size: s)
        case "georgia": return .custom("Georgia", size: s)
        default: return .system(size: s, design: .serif)
        }
    }
    var leading: CGFloat { lineSpacing == "compact" ? 1.5 : lineSpacing == "airy" ? 8 : 4.5 }
    var rowPadding: CGFloat { compact ? 3 : 8 }

    // MARK: colours

    var accent: Color { styled ? palette.accent : .accentColor }
    /// Background and text of reading surfaces; automatic follows the style (light card) or the system.
    var readingBG: Color { surface.colors?.bg ?? (styled ? (palette.dark ? Color(hex: 0xF4ECD8) : .white) : Color(nsColor: .textBackgroundColor)) }
    var readingText: Color { surface.colors?.text ?? (styled ? Color(hex: palette.dark ? 0x3B2F22 : 0x1D1D1F) : Color(nsColor: .labelColor)) }
    /// Light controls on light reading surfaces, dark ones on night; nil follows the window.
    var cardScheme: ColorScheme? {
        switch effectiveSurface {
        case .automatic: return nil
        case .night: return .dark
        default: return .light
        }
    }
    var effectiveSurface: ReadingSurface {
        if surface != .automatic { return surface }
        return styled ? (palette.dark ? .sepia : .paper) : .automatic
    }
}

// MARK: - Chrome

/// A faint drawing of book shelves for premium sidebars.
struct ShelfPattern: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let shelf: CGFloat = 92
            var y: CGFloat = 70
            var seed: UInt64 = 7
            func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            while y < size.height + shelf {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(color), lineWidth: 1)
                var x: CGFloat = 8
                while x < size.width - 10 {
                    let w = 6 + rnd() * 9, h = 44 + rnd() * 30
                    var book = Path(roundedRect: CGRect(x: x, y: y - h, width: w, height: h), cornerRadius: 1.5)
                    if rnd() > 0.85 { book = book.applying(CGAffineTransform(translationX: 0, y: 0)) }
                    ctx.stroke(book, with: .color(color), lineWidth: 0.8)
                    x += w + 2 + (rnd() > 0.8 ? 10 : 0)
                }
                y += shelf
            }
        }
        .allowsHitTesting(false)
    }
}

struct ChromeBackground: View {
    @ObservedObject var look = Appearance.shared
    let sidebar: Bool
    var body: some View {
        let p = look.palette
        if look.styled {
            ZStack(alignment: .top) {
                (sidebar ? p.sidebar : p.content)
                if sidebar && p.pattern { ShelfPattern(color: (p.dark ? Color.white : Color.black).opacity(0.06)) }
            }
            .ignoresSafeArea()
        }
    }
}

extension View {
    /// Styled chrome for a column: hides the default list and form backgrounds only when a style is chosen.
    @ViewBuilder func chrome(sidebar: Bool = false) -> some View {
        if Appearance.shared.styled {
            self.scrollContentBackground(.hidden).background(ChromeBackground(sidebar: sidebar))
        } else { self }
    }
}

// MARK: - PDF with a reading surface

/// PDF pages tinted for the reading surface: sepia and snow multiply the page colour, night inverts it.
final class TintedPDFContainer: NSView {
    let pdf = PDFView()
    private let tint = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displaysPageBreaks = true
        pdf.translatesAutoresizingMaskIntoConstraints = false
        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.wantsLayer = true
        addSubview(pdf); addSubview(tint)
        for v in [pdf, tint] {
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor), v.trailingAnchor.constraint(equalTo: trailingAnchor),
                                         v.topAnchor.constraint(equalTo: topAnchor), v.bottomAnchor.constraint(equalTo: bottomAnchor)])
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { let v = super.hitTest(point); return v === tint ? pdf.hitTest(convert(point, to: pdf)) : v }

    func apply(_ surface: ReadingSurface) {
        pdf.wantsLayer = true
        pdf.layerUsesCoreImageFilters = true
        tint.layer?.backgroundColor = nil
        tint.layer?.compositingFilter = nil
        pdf.contentFilters = []
        pdf.backgroundColor = .underPageBackgroundColor
        switch surface {
        case .sepia, .snow:
            let c = surface.colors!.ns.0
            tint.layer?.backgroundColor = c.cgColor
            tint.layer?.compositingFilter = "multiplyBlendMode"
        case .night:
            let invert = CIFilter(name: "CIColorInvert")!
            let hue = CIFilter(name: "CIHueAdjust")!; hue.setValue(Float.pi, forKey: kCIInputAngleKey)
            pdf.contentFilters = [invert, hue]
        default: break
        }
    }
}
