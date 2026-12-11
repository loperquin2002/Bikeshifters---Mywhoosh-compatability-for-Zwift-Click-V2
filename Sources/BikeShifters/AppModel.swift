import AppKit
import Observation
import BikeShiftersCore

struct LogLine: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
}

/// App-wide state: the controller connection, the mapping profile, and the activity log.
@MainActor
@Observable
final class AppModel {
    let controller = ZwiftClickManager()
    let server = OpenBikeControlServer(deviceID: ProfileStore.deviceID)
    let trainer = TrainerBridge()
    private let engine: MappingEngine
    private var tracker = ButtonStateTracker()
    @ObservationIgnored private var trustTimer: Timer?

    private(set) var pressedButtons: Set<ControllerButton> = []
    private(set) var log: [LogLine] = []
    /// Only checked in keystroke mode; the direct connection doesn't need it.
    private(set) var accessibilityTrusted = false
    /// Log every raw BLE notification as hex (useful when a button doesn't seem to register).
    var logRawPackets = false {
        didSet { controller.logRawPackets = logRawPackets }
    }

    var isEnabled = true {
        didSet {
            engine.isEnabled = isEnabled
            if !isEnabled { engine.releaseAll() }
        }
    }

    var profile: MappingProfile {
        didSet {
            engine.profile = profile // releases held buttons if the mode changed
            ProfileStore.save(profile)
            if profile.outputMode != oldValue.outputMode { applyOutputMode() }
        }
    }

    init() {
        let profile = ProfileStore.load()
        self.profile = profile
        self.engine = MappingEngine(profile: profile, server: server)

        engine.log = { [weak self] in self?.append($0) }
        server.log = { [weak self] in self?.append($0) }
        controller.log = { [weak self] in self?.append($0) }
        trainer.log = { [weak self] in self?.append($0) }
        trainer.server.log = { [weak self] in self?.append($0) }
        controller.onButtons = { [weak self] buttons in self?.buttonsChanged(buttons) }
        controller.onDisconnect = { [weak self] in
            guard let self else { return }
            self.buttonsChanged([])
        }

        applyOutputMode()
        controller.startScanning()
    }

    func requestAccessibility() {
        accessibilityTrusted = KeySender.isTrusted(prompt: true)
        if !accessibilityTrusted { KeySender.openAccessibilitySettings() }
    }

    func resetToMyWhooshDefaults() {
        let current = profile
        var fresh = MappingProfile.myWhooshDefault
        fresh.outputMode = current.outputMode
        fresh.targetAppName = current.targetAppName
        fresh.onlyWhenTargetFrontmost = current.onlyWhenTargetFrontmost
        profile = fresh
    }

    func setCombo(_ combo: KeyCombo?, for button: ControllerButton) {
        var mapping = profile.mapping(for: button)
        mapping.combo = combo
        profile.mappings[button] = mapping
    }

    func setAction(_ action: PressAction, for button: ControllerButton) {
        var mapping = profile.mapping(for: button)
        mapping.action = action
        profile.mappings[button] = mapping
    }

    func setDirect(_ direct: OpenBikeControl.Action?, for button: ControllerButton) {
        var mapping = profile.mapping(for: button)
        mapping.direct = direct
        profile.mappings[button] = mapping
    }

    func test(_ action: OpenBikeControl.Action) { engine.test(action) }

    var appConnectionText: String {
        if let info = server.appInfo { return "Connected: \(info.appID) \(info.version)" }
        if server.isConnected { return "Connected" }
        switch server.state {
        case .stopped: return "Off"
        case .starting: return "Starting…"
        case .failed(let message): return "Problem: \(message)"
        case .ready: return server.isAdvertised ? "Waiting for MyWhoosh" : "Waiting for local network access…"
        }
    }

    func clearLog() { log.removeAll() }

    func shutdown() {
        engine.releaseAll()
        controller.disconnect()
        server.stop()
        trainer.shutdown()
    }

    private func applyOutputMode() {
        trustTimer?.invalidate()
        trustTimer = nil
        switch profile.outputMode {
        case .openBikeControl:
            server.start()
        case .keystrokes:
            server.stop()
            accessibilityTrusted = KeySender.isTrusted()
            startTrustPolling()
        }
    }

    private func buttonsChanged(_ buttons: Set<ControllerButton>) {
        pressedButtons = buttons
        for edge in tracker.update(buttons) {
            engine.handle(edge)
        }
    }

    private func append(_ text: String) {
        log.append(LogLine(text: text))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    /// macOS doesn't notify when Accessibility access changes, so poll cheaply.
    private func startTrustPolling() {
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let trusted = KeySender.isTrusted()
                if trusted != self.accessibilityTrusted { self.accessibilityTrusted = trusted }
            }
        }
    }
}

/// Persists the profile as JSON in UserDefaults.
enum ProfileStore {
    private static let key = "mappingProfile.v1"

    /// Random ID identifying this install to OpenBikeControl apps.
    static let deviceID: String = {
        let key = "openBikeControlDeviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = (0..<6).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    static func load() -> MappingProfile {
        guard let data = UserDefaults.standard.data(forKey: key),
              let profile = try? JSONDecoder().decode(MappingProfile.self, from: data)
        else { return .myWhooshDefault }
        return profile
    }

    static func save(_ profile: MappingProfile) {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
