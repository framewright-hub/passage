import Foundation

/// The window styles and reading surfaces, as plain colour values shared by the Mac and the iPad app, so a style
/// looks the same on both. Each app turns them into its own colour type. Settings keys are shared too.
struct StyleSpec: Identifiable, Equatable {
    let id: String
    let name: String
    let dark: Bool
    let sidebar: UInt32
    let content: UInt32
    let card: UInt32
    let accent: UInt32
    /// A faint line drawing of book shelves in the sidebar.
    var pattern = true

    /// The premium styles; the default style ("native") follows the system and has no colours of its own.
    static let premium: [StyleSpec] = [
        StyleSpec(id: "midnight-scholar", name: "Midnight Scholar", dark: true,
                  sidebar: 0x0E1626, content: 0x142035, card: 0x1B2943, accent: 0xC9A45C),
        StyleSpec(id: "sage-study", name: "Sage Study", dark: false,
                  sidebar: 0xDCE5D8, content: 0xF1F4EE, card: 0xFFFFFF, accent: 0x4F7D55),
        StyleSpec(id: "burgundy-library", name: "Burgundy Library", dark: true,
                  sidebar: 0x260C15, content: 0x30131E, card: 0x3D1A27, accent: 0xE09AAA),
        StyleSpec(id: "ocean-ink", name: "Ocean Ink", dark: true,
                  sidebar: 0x0A1F2C, content: 0x0E2939, card: 0x143448, accent: 0x56B9CF),
    ]

    /// Reading surfaces: background and text. "automatic" follows the style or the system and has no entry.
    static let surfaces: [(id: String, bg: UInt32, text: UInt32)] = [
        ("paper", 0xFFFFFF, 0x1D1D1F),
        ("sepia", 0xF4ECD8, 0x3B2F22),
        ("snow", 0xF6F8FB, 0x1E2A36),
        ("night", 0x1C1E22, 0xD9DCE1),
    ]

    /// UserDefaults keys used by both apps.
    enum Key {
        static let mode = "look.mode", style = "look.style", textSize = "look.textSize", surface = "look.surface"
        static let lineSpacing = "look.lineSpacing", readingFont = "look.readingFont", compact = "look.compact"
        static let citationFormat = "format"
    }
}
