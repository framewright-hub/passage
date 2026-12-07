import SwiftUI

/// Colours and type from spec/tokens.json. See DESIGN.md for where each one is used.
enum Theme {
    static let indigo = Color(red: 0x51 / 255, green: 0x5B / 255, blue: 0x8F / 255)
    static let ink = Color(red: 0x29 / 255, green: 0x2B / 255, blue: 0x49 / 255)
    static let highlight = Color(red: 0xF7 / 255, green: 0xE0 / 255, blue: 0x8A / 255)
    static let sidebarLight = Color(red: 0xF3 / 255, green: 0xEF / 255, blue: 0xE4 / 255)
    static let selectionLight = Color(red: 0xE4 / 255, green: 0xE7 / 255, blue: 0xF3 / 255)
    static let secondaryLight = Color(red: 0x5F / 255, green: 0x5A / 255, blue: 0x4C / 255)

    static func sidebar(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color.primary.opacity(0.06) : sidebarLight }
    static func selection(_ scheme: ColorScheme) -> Color { scheme == .dark ? indigo.opacity(0.35) : selectionLight }
    static func secondaryText(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color.secondary : secondaryLight }

    /// The quote face. The alpha uses the system serif (New York); Source Serif 4 comes when the font is bundled.
    static let quote = Font.system(.title3, design: .serif)
}
