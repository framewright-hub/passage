import Foundation

/// The key combination that opens Quick Search. Modifiers use Carbon's bit values so the app can pass them straight on.
struct HotKeySpec: Codable, Equatable, Hashable {
    static let spaceKey: UInt32 = 49
    static let cmd: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096

    var keyCode: UInt32
    var modifiers: UInt32

    static let controlOption = HotKeySpec(keyCode: spaceKey, modifiers: control | option)
    static let optionSpace = HotKeySpec(keyCode: spaceKey, modifiers: option)
    static let commandShift = HotKeySpec(keyCode: spaceKey, modifiers: cmd | shift)
    static let controlSpace = HotKeySpec(keyCode: spaceKey, modifiers: control)
    static let commandSpace = HotKeySpec(keyCode: spaceKey, modifiers: cmd)

    /// What the shortcut is called in Settings and in the menu, e.g. "Control-Option-Space".
    var name: String {
        var p: [String] = []
        if modifiers & HotKeySpec.control != 0 { p.append("Control") }
        if modifiers & HotKeySpec.option != 0 { p.append("Option") }
        if modifiers & HotKeySpec.shift != 0 { p.append("Shift") }
        if modifiers & HotKeySpec.cmd != 0 { p.append("Command") }
        return (p + [keyCode == HotKeySpec.spaceKey ? "Space" : "Key \(keyCode)"]).joined(separator: "-")
    }

    /// A shortcut the app should not register: no modifier (every typed space would open the panel) or no key.
    var isUsable: Bool {
        modifiers & (HotKeySpec.control | HotKeySpec.option | HotKeySpec.shift | HotKeySpec.cmd) != 0
    }

    static let presets: [HotKeySpec] = [.controlOption, .optionSpace, .commandShift, .controlSpace, .commandSpace]

    /// macOS shortcuts (System Settings > Keyboard > Keyboard Shortcuts) that hold this combination, by their number in
    /// com.apple.symbolichotkeys: 64 Spotlight, 65 Finder search, 60 switch input source.
    var systemShortcut: (id: String, name: String)? {
        if self == .commandSpace { return ("64", "Spotlight") }
        if self == .controlSpace { return ("60", "Select the previous input source") }
        if keyCode == HotKeySpec.spaceKey, modifiers == HotKeySpec.cmd | HotKeySpec.option { return ("65", "Finder search") }
        return nil
    }

    /// `symbolic` is the AppleSymbolicHotKeys dictionary. A shortcut that is not listed is on (the system default).
    func conflict(symbolic: [String: Any]?) -> String? {
        guard let s = systemShortcut else { return nil }
        if let entry = symbolic?[s.id] as? [String: Any], let on = entry["enabled"] as? Bool, !on { return nil }
        if let entry = symbolic?[s.id] as? [String: Any], let on = entry["enabled"] as? Int, on == 0 { return nil }
        // Control-Space only conflicts when more than one input source is on, which cannot be told from here: warn softly
        return s.name
    }
}
