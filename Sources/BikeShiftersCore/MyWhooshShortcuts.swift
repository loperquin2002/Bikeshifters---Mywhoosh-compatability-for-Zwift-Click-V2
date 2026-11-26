import Foundation

/// MyWhoosh's default keyboard shortcuts (per BikeControl's MyWhoosh keymap), used to explain
/// what a binding does in the game.
public enum MyWhooshShortcuts {
    /// Description of the action for each known key code (no modifiers).
    public static let actions: [UInt16: String] = {
        let named: [(String, String)] = [
            ("K", "Shift up – harder gear"),
            ("I", "Shift down – easier gear"),
            ("A", "Steer left (hold)"),
            ("D", "Steer right (hold)"),
            ("←", "Steer / navigate left (hold)"),
            ("→", "Steer / navigate right (hold)"),
            ("H", "Show / hide the on-screen UI"),
            ("1", "Emote: Peace"),
            ("2", "Emote: Wave"),
            ("3", "Emote: Fist Bump"),
            ("4", "Emote: Dab"),
            ("5", "Emote: Elbow Flick"),
            ("6", "Emote: Toast"),
            ("7", "Emote: Thumbs Up"),
        ]
        return Dictionary(uniqueKeysWithValues: named.map { (KeyCodes.code(named: $0.0)!, $0.1) })
    }()

    /// What `combo` does in MyWhoosh, or nil if it isn't one of its known shortcuts.
    public static func action(for combo: KeyCombo) -> String? {
        guard combo.modifiers.isEmpty else { return nil }
        return actions[combo.keyCode]
    }
}
