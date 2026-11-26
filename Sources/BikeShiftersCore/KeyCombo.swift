import Foundation

/// Modifier keys that can be held together with the main key.
public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option  = KeyModifiers(rawValue: 1 << 1)
    public static let shift   = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    /// Symbols in the conventional macOS order (⌃⌥⇧⌘).
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option)  { s += "⌥" }
        if contains(.shift)   { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }

    /// Virtual key codes of the (left-hand) modifier keys, in press order.
    public var virtualKeyCodes: [UInt16] {
        var codes: [UInt16] = []
        if contains(.control) { codes.append(KeyCodes.control) }
        if contains(.option)  { codes.append(KeyCodes.option) }
        if contains(.shift)   { codes.append(KeyCodes.shift) }
        if contains(.command) { codes.append(KeyCodes.command) }
        return codes
    }
}

/// A key plus optional modifiers, e.g. ⇧K. `keyCode` is a macOS virtual key code (kVK_*),
/// which is layout-independent: it names a physical key position.
public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: KeyModifiers

    public init(keyCode: UInt16, modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayName: String {
        modifiers.symbols + KeyCodes.name(for: keyCode)
    }
}
