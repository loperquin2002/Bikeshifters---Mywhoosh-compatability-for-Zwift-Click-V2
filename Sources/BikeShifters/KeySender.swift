import AppKit
import ApplicationServices
import BikeShiftersCore

/// Posts synthetic keyboard events. Only used in keystroke mode. Requires Accessibility,
/// which macOS 27 calls "Device Control and Data Access".
@MainActor
final class KeySender {
    private let source = CGEventSource(stateID: .hidSystemState)

    /// Whether this process may post keyboard events. Pass `prompt: true` to show the system dialog.
    static func isTrusted(prompt: Bool = false) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" // kAXTrustedCheckOptionPrompt, as a literal to avoid a Swift 6 global-var warning
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Press a combo and keep it held: modifiers go down first, then the key.
    func press(_ combo: KeyCombo) {
        let flags = Self.flags(for: combo.modifiers)
        var held: CGEventFlags = []
        // Games often read real modifier key events rather than event flags, so send both.
        for (code, flag) in zip(combo.modifiers.virtualKeyCodes, Self.flagList(for: combo.modifiers)) {
            held.insert(flag)
            post(code, down: true, flags: held)
        }
        post(combo.keyCode, down: true, flags: flags)
    }

    /// Release a combo previously passed to `press`: the key first, then modifiers in reverse.
    func release(_ combo: KeyCombo) {
        var held = Self.flags(for: combo.modifiers)
        post(combo.keyCode, down: false, flags: held)
        for (code, flag) in zip(combo.modifiers.virtualKeyCodes, Self.flagList(for: combo.modifiers)).reversed() {
            held.remove(flag)
            post(code, down: false, flags: held)
        }
    }

    private func post(_ code: UInt16, down: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    private static func flagList(for modifiers: KeyModifiers) -> [CGEventFlags] {
        var list: [CGEventFlags] = []
        if modifiers.contains(.control) { list.append(.maskControl) }
        if modifiers.contains(.option)  { list.append(.maskAlternate) }
        if modifiers.contains(.shift)   { list.append(.maskShift) }
        if modifiers.contains(.command) { list.append(.maskCommand) }
        return list
    }

    private static func flags(for modifiers: KeyModifiers) -> CGEventFlags {
        flagList(for: modifiers).reduce(into: CGEventFlags()) { $0.insert($1) }
    }
}
