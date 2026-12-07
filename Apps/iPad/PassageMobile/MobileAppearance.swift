import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Look and reading comfort, the same choices as Settings, Appearance on the Mac: light or dark, the window style
/// (the default or a premium style from PassageCore's Styles.swift), text size, reading surface, line spacing,
/// reading font, list density, and the citation style. Kept in UserDefaults under the Mac's keys.
final class MobileAppearance: ObservableObject {
    static let shared = MobileAppearance()
    private let d = UserDefaults.standard
    typealias K = StyleSpec.Key

    /// "system", "light", "dark". A premium style decides light or dark itself.
    @Published var mode: String { didSet { d.set(mode, forKey: K.mode) } }
    /// "native" or a StyleSpec id.
    @Published var styleID: String { didSet { d.set(styleID, forKey: K.style) } }
    @Published var textSize: Double { didSet { d.set(textSize, forKey: K.textSize) } }
    /// "automatic", "paper", "sepia", "snow", "night"
    @Published var surface: String { didSet { d.set(surface, forKey: K.surface) } }
    /// "compact", "comfortable", "airy"
    @Published var lineSpacing: String { didSet { d.set(lineSpacing, forKey: K.lineSpacing) } }
    /// "system", "newyork", "georgia"
    @Published var readingFont: String { didSet { d.set(readingFont, forKey: K.readingFont) } }
    @Published var compact: Bool { didSet { d.set(compact, forKey: K.compact) } }
    /// "apa", "pandoc", "latex"
    @Published var citationFormat: String { didSet { d.set(citationFormat, forKey: K.citationFormat) } }

    init() {
        mode = d.string(forKey: K.mode) ?? "system"
        let saved = d.string(forKey: K.style) ?? "native"
        styleID = StyleSpec.premium.contains { $0.id == saved } ? saved : "native"
        textSize = d.object(forKey: K.textSize) as? Double ?? 15
        surface = d.string(forKey: K.surface) ?? "automatic"
        lineSpacing = d.string(forKey: K.lineSpacing) ?? "comfortable"
        readingFont = d.string(forKey: K.readingFont) ?? "newyork"
        compact = d.bool(forKey: K.compact)
        citationFormat = d.string(forKey: K.citationFormat) ?? "apa"
    }

    var style: StyleSpec? { StyleSpec.premium.first { $0.id == styleID } }

    /// nil follows the system.
    var colorScheme: ColorScheme? {
        if let s = style { return s.dark ? .dark : .light }
        switch mode { case "light": return .light; case "dark": return .dark; default: return nil }
    }

    // MARK: colours

    var accent: Color { style.map { Color(hex: $0.accent) } ?? Theme.indigo }
    /// Accent for text and tint: in the Study Desk look a lighter indigo at night, so links read on the dark canvas.
    func accentText(_ scheme: ColorScheme) -> Color { style == nil ? Desk.accentText.of(scheme) : accent }
    /// Body text on cards and the canvas.
    func text(_ scheme: ColorScheme) -> Color { style == nil ? Desk.text.of(scheme) : .primary }
    func muted(_ scheme: ColorScheme) -> Color { style == nil ? Desk.muted.of(scheme) : .secondary }
    /// The one dark card per screen and its text; a premium style uses its accent.
    func darkCard(_ scheme: ColorScheme) -> Color {
        guard let s = style else { return Desk.dark.of(scheme) }
        return Color(hex: s.dark ? s.sidebar : 0x1F1F24)
    }
    var lamp: Color { style.map { Color(hex: $0.accent) } ?? Desk.lamp }
    var onLamp: Color { style == nil ? Desk.onLamp : onAccent }
    func danger(_ scheme: ColorScheme) -> Color { style == nil ? Desk.danger.of(scheme) : .red }
    func ok(_ scheme: ColorScheme) -> Color { style == nil ? Desk.ok.of(scheme) : .green }
    /// A second paper tone inside cards: date tiles, fields, chips.
    func card2(_ scheme: ColorScheme) -> Color { style == nil ? Desk.card2.of(scheme) : Color.primary.opacity(0.06) }
    func line(_ scheme: ColorScheme) -> Color { style == nil ? Desk.line.of(scheme) : Color.secondary.opacity(0.25) }
    /// Text on an accent fill: dark on the light accents of the dark styles, white otherwise.
    var onAccent: Color {
        guard let a = style?.accent else { return .white }
        let r = Double((a >> 16) & 0xFF), g = Double((a >> 8) & 0xFF), b = Double(a & 0xFF)
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.5 ? Color(hex: 0x141414) : .white
    }
    func sidebar(_ scheme: ColorScheme) -> Color { style.map { Color(hex: $0.sidebar) } ?? Theme.sidebar(scheme) }
    /// The canvas behind the cards: the indigo mist of the Study Desk, or the style's content colour.
    func content(_ scheme: ColorScheme) -> Color { style.map { Color(hex: $0.content) } ?? Desk.canvas.of(scheme) }
    func card(_ scheme: ColorScheme) -> Color { style.map { Color(hex: $0.card) } ?? Desk.card.of(scheme) }
    func selection(_ scheme: ColorScheme) -> Color { style == nil ? Theme.selection(scheme) : accent.opacity(0.22) }

    /// The reading surface in use: automatic follows the style (sepia on dark styles, paper on light ones) or the system.
    var effectiveSurface: String {
        if surface != "automatic" { return surface }
        if let s = style { return s.dark ? "sepia" : "paper" }
        return "automatic"
    }
    private var surfaceColors: (bg: UInt32, text: UInt32)? {
        StyleSpec.surfaces.first { $0.id == effectiveSurface }.map { ($0.bg, $0.text) }
    }
    func readingBG(_ scheme: ColorScheme) -> Color { surfaceColors.map { Color(hex: $0.bg) } ?? card(scheme) }
    func readingText(_ scheme: ColorScheme) -> Color { surfaceColors.map { Color(hex: $0.text) } ?? .primary }

    // MARK: type

    /// The system text size (Dynamic Type) as a factor, set by RootView; the app's own text size multiplies it.
    @Published var system: Double = 1
    var scale: Double { textSize / 15 * system }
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
    var rowPadding: CGFloat { compact ? 2 : 6 }
}

/// A faint drawing of book shelves for the sidebar of a premium style, as on the Mac.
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
                    ctx.stroke(Path(roundedRect: CGRect(x: x, y: y - h, width: w, height: h), cornerRadius: 1.5), with: .color(color), lineWidth: 0.8)
                    x += w + 2 + (rnd() > 0.8 ? 10 : 0)
                }
                y += shelf
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// The page of a PDF on the chosen reading surface: sepia and snow tint the paper, night inverts it.
    @ViewBuilder func readingSurface(_ surface: String) -> some View {
        switch surface {
        case "sepia", "snow":
            let c = StyleSpec.surfaces.first { $0.id == surface }!.bg
            self.overlay(Color(hex: c).blendMode(.multiply).allowsHitTesting(false))
        case "night":
            self.colorInvert().hueRotation(.degrees(180))
        default:
            self
        }
    }
}

/// Secondary text in the current look. The system `.secondary` is a see-through grey that falls to about 3.3:1
/// on the Study Desk paper cards in light mode; `muted` keeps 4.5:1 or more on every Study Desk surface.
/// A premium style still gets the system `.secondary`.
struct MutedText: ViewModifier {
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.foregroundStyle(look.muted(scheme)) }
}

extension View {
    func muted() -> some View { modifier(MutedText()) }
}
