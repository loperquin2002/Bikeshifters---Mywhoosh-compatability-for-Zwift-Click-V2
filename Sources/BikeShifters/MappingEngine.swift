import AppKit
import BikeShiftersCore

/// Turns button press/release edges into OpenBikeControl actions or keystrokes, per the current profile.
@MainActor
final class MappingEngine {
    /// What a button resolves to in the current output mode.
    private enum Command: Equatable {
        case key(KeyCombo)
        case direct(OpenBikeControl.Action)

        var name: String {
            switch self {
            case .key(let combo): combo.displayName
            case .direct(let action): action.label
            }
        }
    }

    private let server: OpenBikeControlServer
    /// Created on first use, so OpenBikeControl mode never touches the keystroke APIs.
    private lazy var sender = KeySender()
    private var repeatTasks: [ControllerButton: Task<Void, Never>] = [:]
    /// Commands currently held down by `.hold` buttons, so release sends the same command even if
    /// the mapping changed while the button was down.
    private var held: [ControllerButton: Command] = [:]

    var profile: MappingProfile {
        didSet { if profile.outputMode != oldValue.outputMode { releaseAll() } }
    }
    var isEnabled = true
    /// Called with a human-readable description of every action, or why it was skipped.
    var log: (String) -> Void = { _ in }

    init(profile: MappingProfile, server: OpenBikeControlServer) {
        self.profile = profile
        self.server = server
    }

    func handle(_ edge: ButtonStateTracker.Edge) {
        switch edge {
        case .pressed(let button): pressed(button)
        case .released(let button): released(button)
        }
    }

    /// Release anything still held (on disconnect, disable, mode change, or quit).
    func releaseAll() {
        repeatTasks.values.forEach { $0.cancel() }
        repeatTasks.removeAll()
        let commands = held.values
        held.removeAll()
        commands.forEach(up)
    }

    /// Send one action to the connected app, independent of any controller button.
    func test(_ action: OpenBikeControl.Action) {
        guard let problem = down(.direct(action)) else {
            up(.direct(action))
            log("Test → \(action.label)")
            return
        }
        log("Test \(action.label): skipped – \(problem)")
    }

    private func command(for mapping: ButtonMapping) -> Command? {
        switch profile.outputMode {
        case .openBikeControl: mapping.direct.map(Command.direct)
        case .keystrokes: mapping.combo.map(Command.key)
        }
    }

    private func pressed(_ button: ControllerButton) {
        let mapping = profile.mapping(for: button)
        guard isEnabled, let command = command(for: mapping) else { return }
        if let problem = down(command) {
            log("\(button.displayName): \(command.name) skipped – \(problem)")
            return
        }
        switch mapping.action {
        case .tap:
            up(command)
            log("\(button.displayName) → \(command.name)")
        case .hold:
            held[button] = command
            log("\(button.displayName) → \(command.name) (down)")
        case .repeatWhileHeld:
            up(command)
            log("\(button.displayName) → \(command.name)")
            let delay = Duration.milliseconds(max(50, profile.repeatDelayMs))
            // A direct press + release takes two 50 ms message slots, so don't queue faster than that.
            let interval = Duration.milliseconds(max(100, profile.repeatIntervalMs))
            repeatTasks[button]?.cancel()
            repeatTasks[button] = Task { [weak self] in
                try? await Task.sleep(for: delay)
                while !Task.isCancelled {
                    guard let self, self.isEnabled, self.down(command) == nil else { return }
                    self.up(command)
                    try? await Task.sleep(for: interval)
                }
            }
        }
    }

    private func released(_ button: ControllerButton) {
        repeatTasks.removeValue(forKey: button)?.cancel()
        guard let command = held.removeValue(forKey: button) else { return }
        // Another button may still be holding the same key or action.
        if !held.values.contains(command) { up(command) }
        log("\(button.displayName) → \(command.name) (up)")
    }

    /// Press. Returns why it couldn't be sent, or nil on success.
    private func down(_ command: Command) -> String? {
        switch command {
        case .key(let combo):
            guard KeySender.isTrusted() else { return "Device Control and Data Access not granted" }
            guard targetIsFrontmost() else { return "\(profile.targetAppName) is not the frontmost app" }
            sender.press(combo)
            return nil
        case .direct(let action):
            switch server.send(action, pressed: true) {
            case .sent: return nil
            case .noClient: return "MyWhoosh is not connected"
            case .unsupported: return "MyWhoosh doesn't support it"
            }
        }
    }

    private func up(_ command: Command) {
        switch command {
        case .key(let combo): sender.release(combo)
        case .direct(let action): server.send(action, pressed: false)
        }
    }

    private func targetIsFrontmost() -> Bool {
        guard profile.onlyWhenTargetFrontmost else { return true }
        let target = profile.targetAppName.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, let app = NSWorkspace.shared.frontmostApplication else { return true }
        let names = [app.localizedName, app.bundleIdentifier, app.executableURL?.lastPathComponent].compactMap { $0 }
        return names.contains { $0.localizedCaseInsensitiveContains(target) }
    }
}
