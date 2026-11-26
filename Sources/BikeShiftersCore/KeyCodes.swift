import Foundation

/// macOS virtual key codes (the kVK_* constants from Carbon's HIToolbox/Events.h),
/// duplicated here so the core module doesn't need Carbon.
public enum KeyCodes {
    public static let shift: UInt16   = 0x38
    public static let control: UInt16 = 0x3B
    public static let option: UInt16  = 0x3A
    public static let command: UInt16 = 0x37

    /// Key codes that are modifiers themselves and can't be the "main" key of a combo.
    public static let modifierCodes: Set<UInt16> = [0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F]

    /// Named keys, in the order they're offered in the picker.
    public static let all: [(code: UInt16, name: String)] = [
        // Letters (ANSI positions)
        (0x00, "A"), (0x0B, "B"), (0x08, "C"), (0x02, "D"), (0x0E, "E"), (0x03, "F"),
        (0x05, "G"), (0x04, "H"), (0x22, "I"), (0x26, "J"), (0x28, "K"), (0x25, "L"),
        (0x2E, "M"), (0x2D, "N"), (0x1F, "O"), (0x23, "P"), (0x0C, "Q"), (0x0F, "R"),
        (0x01, "S"), (0x11, "T"), (0x20, "U"), (0x09, "V"), (0x0D, "W"), (0x07, "X"),
        (0x10, "Y"), (0x06, "Z"),
        // Digits
        (0x1D, "0"), (0x12, "1"), (0x13, "2"), (0x14, "3"), (0x15, "4"),
        (0x17, "5"), (0x16, "6"), (0x1A, "7"), (0x1C, "8"), (0x19, "9"),
        // Arrows & navigation
        (0x7E, "↑"), (0x7D, "↓"), (0x7B, "←"), (0x7C, "→"),
        (0x73, "Home"), (0x77, "End"), (0x74, "Page Up"), (0x79, "Page Down"),
        // Whitespace & editing
        (0x31, "Space"), (0x24, "Return"), (0x30, "Tab"), (0x35, "Esc"),
        (0x33, "Delete"), (0x75, "Fwd Delete"),
        // Punctuation
        (0x1B, "-"), (0x18, "="), (0x21, "["), (0x1E, "]"), (0x2A, "\\"),
        (0x29, ";"), (0x27, "'"), (0x2B, ","), (0x2F, "."), (0x2C, "/"), (0x32, "`"),
        // Function keys
        (0x7A, "F1"), (0x78, "F2"), (0x63, "F3"), (0x76, "F4"), (0x60, "F5"), (0x61, "F6"),
        (0x62, "F7"), (0x64, "F8"), (0x65, "F9"), (0x6D, "F10"), (0x67, "F11"), (0x6F, "F12"),
        // Keypad
        (0x52, "Num 0"), (0x53, "Num 1"), (0x54, "Num 2"), (0x55, "Num 3"), (0x56, "Num 4"),
        (0x57, "Num 5"), (0x58, "Num 6"), (0x59, "Num 7"), (0x5B, "Num 8"), (0x5C, "Num 9"),
        (0x45, "Num +"), (0x4E, "Num -"), (0x43, "Num *"), (0x4B, "Num /"), (0x4C, "Num Enter"),
    ]

    private static let namesByCode: [UInt16: String] =
        Dictionary(all.map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })

    public static func name(for code: UInt16) -> String {
        namesByCode[code] ?? String(format: "Key 0x%02X", code)
    }

    public static func code(named name: String) -> UInt16? {
        all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.code
    }
}
