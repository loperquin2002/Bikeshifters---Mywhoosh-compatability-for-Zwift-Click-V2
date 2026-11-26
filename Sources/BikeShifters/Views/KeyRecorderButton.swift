import AppKit
import SwiftUI
import BikeShiftersCore

/// A button that shows the current combo; click it, then press a key (with modifiers) to record.
/// Esc cancels recording, Delete clears the binding.
struct KeyRecorderButton: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void

    // `State` used as a plain wrapper type (not `@State`), so this builds without Xcode's macro plugin.
    private let recordingState = State(initialValue: false)
    private let monitorState = State<Any?>(initialValue: nil)

    private var recording: Bool {
        get { recordingState.wrappedValue }
        nonmutating set { recordingState.wrappedValue = newValue }
    }

    private var monitor: Any? {
        get { monitorState.wrappedValue }
        nonmutating set { monitorState.wrappedValue = newValue }
    }

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "Press a key…" : (combo?.displayName ?? "Not set"))
                .monospaced()
                .frame(minWidth: 110)
                .foregroundStyle(recording ? Color.accentColor : (combo == nil ? .secondary : .primary))
        }
        .help("Click, then press the key combination to send. Esc cancels, Delete clears.")
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil // swallow the key so it doesn't trigger UI shortcuts
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    private func handle(_ event: NSEvent) {
        let code = UInt16(event.keyCode)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.isEmpty, code == 0x35 { stop(); return }            // Esc: cancel
        if flags.isEmpty, code == 0x33 || code == 0x75 {              // Delete: clear
            onChange(nil); stop(); return
        }
        guard !KeyCodes.modifierCodes.contains(code) else { return }
        var modifiers: KeyModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        onChange(KeyCombo(keyCode: code, modifiers: modifiers))
        stop()
    }
}
