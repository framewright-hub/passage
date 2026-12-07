import SwiftUI

/// Colours and type from spec/tokens.json. See DESIGN.md for where each one is used.
enum Theme {
    static let indigo = Color(red: 0x51 / 255, green: 0x5B / 255, blue: 0x8F / 255)
    static let ink = Color(red: 0x29 / 255, green: 0x2B / 255, blue: 0x49 / 255)
    static let highlight = Color(red: 0xF7 / 255, green: 0xE0 / 255, blue: 0x8A / 255)
    static let sidebarLight = Color(red: 0xF3 / 255, green: 0xEF / 255, blue: 0xE4 / 255)
    static let selectionLight = Color(red: 0xE4 / 255, green: 0xE7 / 255, blue: 0xF3 / 255)
    static let secondaryLight = Color(red: 0x5F / 255, green: 0x5A / 255, blue: 0x4C / 255)

    static func sidebar(_ scheme: ColorScheme) -> Color { Desk.side.of(scheme) }
    static func selection(_ scheme: ColorScheme) -> Color { Desk.selection.of(scheme) }
    static func secondaryText(_ scheme: ColorScheme) -> Color { Desk.muted.of(scheme) }

    /// The quote face. The alpha uses the system serif (New York); Source Serif 4 comes when the font is bundled.
    static let quote = Font.system(.title3, design: .serif)
    /// Titles and figures in the Study Desk look: the system serif (New York), as the brand's Source Serif 4 is not bundled.
    /// Follows the system text size (Dynamic Type) through `type`, which RootView keeps current.
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size * type, weight: weight, design: .serif) }

    /// The system text size as a factor of the default (Large = 1), capped at Accessibility 2 like the rest of the app.
    /// Set by RootView before it publishes `MobileAppearance.system`, so every view drawn after that change reads the new value.
    nonisolated(unsafe) static var type: CGFloat = 1

    static func typeFactor(_ size: DynamicTypeSize) -> CGFloat {
        // body sizes of each step divided by the default 17 pt
        let body: CGFloat
        switch size {
        case .xSmall: body = 14
        case .small: body = 15
        case .medium: body = 16
        case .large: body = 17
        case .xLarge: body = 19
        case .xxLarge: body = 21
        case .xxxLarge: body = 23
        case .accessibility1: body = 28
        default: body = 33   // Accessibility 2 and above, the cap set in RootView
        }
        return body / 17
    }
}

/// A colour with a light and a dark value, picked by the view's colour scheme.
struct Pair {
    let light: UInt32, dark: UInt32
    func of(_ scheme: ColorScheme) -> Color { Color(hex: scheme == .dark ? dark : light) }
}

/// The Study Desk palette (spec/tokens.json, studyDesk): drawn from the app icon. Paper cards from the quote marks on
/// a mist of the icon's indigo, ink from its shadow, and the highlighter of the Mac app as the one bright accent.
/// Every text pair passes 4.5:1 (rnd prototype, palette sheet).
enum Desk {
    static let canvas = Pair(light: 0xCDD1E4, dark: 0x14152A)
    static let side = Pair(light: 0xF3EFE4, dark: 0x1B1D35)
    static let card = Pair(light: 0xFAF7EF, dark: 0x22254A)
    static let card2 = Pair(light: 0xF1EDE2, dark: 0x2A2D55)
    static let line = Pair(light: 0xE2DCCD, dark: 0x363A66)
    static let text = Pair(light: 0x292B49, dark: 0xF3EFE4)
    static let muted = Pair(light: 0x5F5A4C, dark: 0xBDB9CC)
    /// Links, the chosen sidebar row and tab: indigo, lighter at night so it reads on the dark canvas.
    static let accentText = Pair(light: 0x4D5688, dark: 0xB4BAE0)
    static let selection = Pair(light: 0xE4E7F3, dark: 0x2F3566)
    /// The one dark card per screen (Continue, the chosen passage) and the text on it.
    static let dark = Pair(light: 0x292B49, dark: 0x343B70)
    static let onDark = Color(hex: 0xFAF7EF)
    static let onDark2 = Color(hex: 0xC9CCE2)
    static let lamp = Color(hex: 0xF7E08A)
    static let onLamp = Color(hex: 0x292B49)
    static let danger = Pair(light: 0x914034, dark: 0xE59A8C)
    static let ok = Pair(light: 0x326248, dark: 0x8CCBA5)
    /// Reading status in the ring: done, reading, to read, not planned.
    static let ring = [Pair(light: 0x292B49, dark: 0xF3EFE4), Pair(light: 0x515B8F, dark: 0x8E97C9),
                       Pair(light: 0xA7AED2, dark: 0x515B8F), Pair(light: 0xE2DCCD, dark: 0x363A66)]
}

/// A Study Desk card: paper on the canvas, 24 pt corners, no border.
struct DeskCard: ViewModifier {
    var fill: Color
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(fill))
    }
}

extension View {
    func deskCard(_ fill: Color, padding: CGFloat = 18) -> some View { modifier(DeskCard(fill: fill, padding: padding)) }

    /// A list row as its own paper card on the canvas; the chosen row takes the selection tint.
    func deskRow(_ selected: Bool, _ look: MobileAppearance, _ scheme: ColorScheme) -> some View {
        listRowBackground(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(selected ? look.selection(scheme) : look.card(scheme))
                            .padding(.vertical, 3))
            .listRowSeparator(.hidden)
    }
}

/// A big filled button: indigo on paper, the highlighter on a dark card.
struct DeskButtonStyle: ButtonStyle {
    var fill: Color
    var text: Color
    /// Read when the parent draws, so a new Dynamic Type size changes the style value and SwiftUI draws it again.
    var scale: CGFloat = Theme.type
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15 * scale, weight: .semibold))   // follows Dynamic Type like the serif titles
            .padding(.horizontal, 18).frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill))
            .foregroundStyle(text)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
