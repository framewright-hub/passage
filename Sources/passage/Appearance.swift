import SwiftUI
import AppKit
import PDFKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// A colour with a light and a dark value, resolved by the appearance it is drawn in.
    static func pair(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in NSColor(hex: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light) }
    }
}

extension Color {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color { Color(nsColor: .pair(light, dark)) }
}

/// The Passage palette, drawn from the app icon (the same tokens as the iPad's Study Desk): paper cards from the quote
/// marks on a mist of the icon's indigo, ink from its shadow, and the highlighter as the one bright accent.
/// Every text pair passes WCAG AA 4.5:1 in both light and dark.
enum Desk {
    static let canvas = NSColor.pair(0xCDD1E4, 0x14152A)
    /// The Reading Room (0.12): the window itself is paper by day, so papers, quotes and lists sit on one sheet.
    static let paper = NSColor.pair(0xFAF7EF, 0x14152A)
    /// Cards on the paper: a shade lighter by day, the dark card at night.
    static let sheet = NSColor.pair(0xFFFDF8, 0x22254A)
    static let side = NSColor.pair(0xF3EFE4, 0x1B1D35)
    static let card = NSColor.pair(0xFAF7EF, 0x22254A)
    static let line = NSColor.pair(0xE2DCCD, 0x363A66)
    static let ink = NSColor.pair(0x292B49, 0xF3EFE4)
    static let muted = NSColor.pair(0x5F5A4C, 0xBDB9CC)
    /// Buttons, toggles and the selected row: the icon's indigo in both modes, white text on it.
    static let primary = NSColor(hex: 0x515B8F)
    /// Links, icons and active tabs: indigo, lighter at night so it reads on the dark canvas. By day a shade darker
    /// than the icon (#485183 for #515B8F) because Mac lists sit straight on the mist: 5.0:1 there, 7.1:1 on paper.
    static let primaryText = NSColor.pair(0x485183, 0xB4BAE0)
    static let primarySoft = NSColor.pair(0xE4E7F3, 0x2F3566)
    static let highlight = NSColor(hex: 0xF7E08A)
    /// Overdue and Check errors; by day a shade darker than the iPad's #A3483A so it passes 4.5:1 on the mist too.
    static let danger = NSColor.pair(0x8F3D2E, 0xE59A8C)
    static let success = NSColor.pair(0x3F7A5A, 0x8CCBA5)
    /// PDF pages stay light paper in both modes.
    static let pdfPage = NSColor(hex: 0xFAF7EF)
}

/// Text in the Passage style: ink and muted from the palette instead of the system greys, which reach only
/// 3.6 to 3.9:1 on the mist and paper. In a selected row (raised background) it turns white like system text.
struct DeskText: ShapeStyle {
    enum Level { case primary, secondary, tertiary }
    var level = Level.primary
    func resolve(in env: EnvironmentValues) -> Color {
        let dark = env.colorScheme == .dark
        if env.backgroundProminence == .increased { return .white.opacity(level == .primary ? 1 : 0.85) }
        switch level {
        case .primary: return Color(hex: dark ? 0xF3EFE4 : 0x292B49)
        case .secondary: return Color(hex: dark ? 0xBDB9CC : 0x5F5A4C)
        case .tertiary: return Color(hex: dark ? 0xBDB9CC : 0x5F5A4C, opacity: 0.6)
        }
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
    /// Light and dark values in one style: it follows the Light or dark setting instead of fixing it.
    var adaptive = false
    /// Fill of buttons, toggles and the selected row when it differs from the accent (which also colours text).
    var fill: Color? = nil

    static func == (a: Palette, b: Palette) -> Bool { a.id == b.id }

    static let native = Palette(id: "native", name: "macOS", group: .native, dark: false,
                                sidebar: .clear, content: .clear, card: .clear, accent: .accentColor)

    static let passage = Palette(id: "passage", name: "Passage", group: .premium, dark: false,
                                 sidebar: Color(nsColor: Desk.side), content: Color(nsColor: Desk.paper),
                                 card: Color(nsColor: Desk.sheet), accent: Color(nsColor: Desk.primaryText),
                                 adaptive: true, fill: Color(nsColor: Desk.primary))

    /// The premium styles come from PassageCore (Styles.swift), so the iPad app shows the same colours;
    /// the Passage style, with its light and dark values, comes first.
    static let premium: [Palette] = [passage] + StyleSpec.premium.map { s in
        Palette(id: s.id, name: s.name, group: .premium, dark: s.dark, sidebar: Color(hex: s.sidebar),
                content: Color(hex: s.content), card: Color(hex: s.card), accent: Color(hex: s.accent), pattern: s.pattern)
    }

    static let all: [Palette] = [native] + premium
}

/// A plain surface for reading: passages, notes, drafts and the PDF backdrop.
enum ReadingSurface: String, CaseIterable, Identifiable {
    case automatic, paper, sepia, snow, night
    /// The Passage style's own surface (paper by day, the dark card at night); chosen by Automatic, not listed.
    case desk
    /// The surfaces offered in Settings.
    static let choices: [ReadingSurface] = [.automatic, .paper, .sepia, .snow, .night]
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
        case .desk: return (Color(nsColor: Desk.card), Color(nsColor: Desk.ink), (Desk.card, Desk.ink))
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
        // from 0.12 the Passage style (paper, serif titles) is the default: a style that was picked is kept, and a copy that
        // never had one picked (new, or left on macOS) starts with Passage
        let saved = d.string(forKey: "look.style") ?? "passage"
        // styles that no longer exist (the country styles were removed) fall back to macOS
        styleID = Palette.all.contains { $0.id == saved } ? saved : "native"
        textSize = d.object(forKey: "look.textSize") as? Double ?? 15
        let savedSurface = ReadingSurface(rawValue: d.string(forKey: "look.surface") ?? "") ?? .automatic
        surface = ReadingSurface.choices.contains(savedSurface) ? savedSurface : .automatic
        lineSpacing = d.string(forKey: "look.lineSpacing") ?? "comfortable"
        readingFont = d.string(forKey: "look.readingFont") ?? "newyork"
        compact = d.bool(forKey: "look.compact")
    }

    var palette: Palette { Palette.all.first { $0.id == styleID } ?? .native }
    var styled: Bool { palette.group != .native }
    /// A style that fixes light or dark itself; macOS and Passage follow the Light or dark setting.
    var fixesMode: Bool { styled && !palette.adaptive }

    /// Window appearance: a style decides light or dark; the macOS and Passage styles follow the user's choice.
    func apply() {
        if fixesMode { NSApp?.appearance = NSAppearance(named: palette.dark ? .darkAqua : .aqua) }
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
    /// Fill of buttons, toggles, progress and the selected row (the window's tint).
    var tint: Color { styled ? (palette.fill ?? palette.accent) : .accentColor }
    /// Highlights from PDFs: the Passage highlighter, system yellow elsewhere.
    var highlight: Color { palette.adaptive ? Color(nsColor: Desk.highlight) : .yellow }
    var success: Color { palette.adaptive ? Color(nsColor: Desk.success) : .green }
    var danger: Color { palette.adaptive ? Color(nsColor: Desk.danger) : .red }

    // MARK: Reading Room tokens (top bar, Search, Dashboard)

    /// The window's own background: paper in the Passage style, the style's content colour or the system's otherwise.
    var paper: Color { styled ? palette.content : Color(nsColor: .windowBackgroundColor) }
    /// Main text. The Passage style uses its ink; other styles the system label.
    var ink: Color { palette.adaptive ? Color(nsColor: Desk.ink) : .primary }
    /// Secondary text that still passes 4.5:1 (the system's secondary label does not on every background).
    var muted: Color { palette.adaptive ? Color(nsColor: Desk.muted) : .primary.opacity(0.7) }
    /// Hairlines between regions.
    var line: Color { palette.adaptive ? Color(nsColor: Desk.line) : Color.primary.opacity(0.14) }
    /// A quiet fill for the selected result and the empty part of progress bars.
    var soft: Color { palette.adaptive ? Color(nsColor: Desk.primarySoft) : accent.opacity(0.14) }
    /// Titles of papers, drafts and sections: the reading serif (New York unless Georgia was chosen).
    func title(_ size: Double, _ weight: Font.Weight = .regular) -> Font {
        let s = size * scale
        return readingFont == "georgia" ? .custom("Georgia", size: s).weight(weight) : .system(size: s, weight: weight, design: .serif)
    }

    /// Background and text of reading surfaces; automatic follows the style (light card) or the system.
    var readingBG: Color { effectiveSurface.colors?.bg ?? Color(nsColor: .textBackgroundColor) }
    var readingText: Color { effectiveSurface.colors?.text ?? Color(nsColor: .labelColor) }
    /// Light controls on light reading surfaces, dark ones on night; nil follows the window.
    var cardScheme: ColorScheme? {
        switch effectiveSurface {
        case .automatic, .desk: return nil
        case .night: return .dark
        default: return .light
        }
    }
    var effectiveSurface: ReadingSurface {
        if surface != .automatic { return surface }
        if palette.adaptive { return .desk }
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
        if Appearance.shared.palette.adaptive && !sidebar {
            // the sidebar keeps the system label colours: its count badges draw text and capsule from one level
            self.foregroundStyle(DeskText(), DeskText(level: .secondary), DeskText(level: .tertiary))
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ChromeBackground(sidebar: sidebar))
        } else if Appearance.shared.styled {
            self.scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ChromeBackground(sidebar: sidebar))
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
        // in the Passage style the page lies on the paper of the window, not on the system's grey backdrop
        pdf.backgroundColor = surface == .desk ? Desk.sheet : .underPageBackgroundColor
        switch surface {
        case .sepia, .snow, .desk:
            let c = surface == .desk ? Desk.pdfPage : surface.colors!.ns.0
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
