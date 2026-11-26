import Foundation

/// What happens while a controller button is held.
public enum PressAction: String, Codable, CaseIterable, Sendable {
    /// Press and release the key once when the button goes down.
    case tap
    /// Key goes down with the button and comes up with it (good for steering).
    case hold
    /// Tap once, then keep tapping while the button is held (good for shifting several gears).
    case repeatWhileHeld

    public var label: String {
        switch self {
        case .tap: "Tap"
        case .hold: "Hold"
        case .repeatWhileHeld: "Repeat"
        }
    }
}

/// How button presses reach the training app.
public enum OutputMode: String, Codable, CaseIterable, Sendable {
    /// MyWhoosh connects to us over the network. Needs no Device Control and Data Access.
    case openBikeControl
    /// Synthetic key presses. Works with any app and key, but needs Device Control and Data Access.
    case keystrokes

    public var label: String {
        switch self {
        case .openBikeControl: "Direct connection (OpenBikeControl)"
        case .keystrokes: "Keystrokes"
        }
    }
}

public struct ButtonMapping: Codable, Hashable, Sendable {
    /// Key sent in `.keystrokes` mode.
    public var combo: KeyCombo?
    /// Action sent in `.openBikeControl` mode.
    public var direct: OpenBikeControl.Action?
    public var action: PressAction

    public init(combo: KeyCombo?, direct: OpenBikeControl.Action? = nil, action: PressAction = .tap) {
        self.combo = combo
        self.direct = direct
        self.action = action
    }
}

/// The full set of button → key assignments plus behaviour settings. Persisted as JSON.
public struct MappingProfile: Codable, Hashable, Sendable {
    public var mappings: [ControllerButton: ButtonMapping]
    public var outputMode: OutputMode
    /// Only send keys while an app whose name contains `targetAppName` is frontmost.
    public var onlyWhenTargetFrontmost: Bool
    public var targetAppName: String
    /// Repeat timing for `.repeatWhileHeld`, in milliseconds.
    public var repeatDelayMs: Int
    public var repeatIntervalMs: Int

    public init(
        mappings: [ControllerButton: ButtonMapping],
        outputMode: OutputMode = .openBikeControl,
        onlyWhenTargetFrontmost: Bool = true,
        targetAppName: String = "MyWhoosh",
        repeatDelayMs: Int = 400,
        repeatIntervalMs: Int = 180
    ) {
        self.mappings = mappings
        self.outputMode = outputMode
        self.onlyWhenTargetFrontmost = onlyWhenTargetFrontmost
        self.targetAppName = targetAppName
        self.repeatDelayMs = repeatDelayMs
        self.repeatIntervalMs = repeatIntervalMs
    }

    /// Profiles saved before OpenBikeControl mode have no `outputMode`. Keep their mappings and
    /// work out the equivalent direct action for each key.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mappings = try c.decode([ControllerButton: ButtonMapping].self, forKey: .mappings)
        onlyWhenTargetFrontmost = try c.decode(Bool.self, forKey: .onlyWhenTargetFrontmost)
        targetAppName = try c.decode(String.self, forKey: .targetAppName)
        repeatDelayMs = try c.decode(Int.self, forKey: .repeatDelayMs)
        repeatIntervalMs = try c.decode(Int.self, forKey: .repeatIntervalMs)
        if let mode = try c.decodeIfPresent(OutputMode.self, forKey: .outputMode) {
            outputMode = mode
        } else {
            outputMode = .openBikeControl
            for (button, mapping) in mappings {
                mappings[button]?.direct = mapping.combo.flatMap(OpenBikeControl.Action.init(equivalentTo:))
            }
        }
    }

    public func mapping(for button: ControllerButton) -> ButtonMapping {
        mappings[button] ?? ButtonMapping(combo: nil)
    }

    /// MyWhoosh's default keyboard controls (per BikeControl's MyWhoosh keymap):
    /// K = shift up (harder), I = shift down (easier), A / D = steer left / right (held),
    /// H = toggle UI. The Click v2's left puck is locked to Zwift by default, so B on the
    /// right puck doubles as shift down.
    public static let myWhooshDefault: MappingProfile = {
        func map(_ name: String, _ action: PressAction) -> ButtonMapping {
            let combo = KeyCombo(keyCode: KeyCodes.code(named: name)!)
            return ButtonMapping(combo: combo, direct: OpenBikeControl.Action(equivalentTo: combo), action: action)
        }
        let shiftUp = map("K", .repeatWhileHeld)
        let shiftDown = map("I", .repeatWhileHeld)
        return MappingProfile(mappings: [
            // Click v2
            .shiftUpRight: shiftUp,                                   // +
            .shiftUpLeft: shiftDown,                                  // −
            .b: shiftDown,
            .navigationLeft: map("A", .hold),
            .navigationRight: map("D", .hold),
            .y: map("H", .tap),
            // Ride
            .shiftDownRight: shiftDown,
            .shiftDownLeft: shiftDown,
            // Click v1
            .clickPlus: shiftUp,
            .clickMinus: shiftDown,
        ])
    }()
}

/// Turns successive "which buttons are down" snapshots into press / release edges.
public struct ButtonStateTracker: Sendable {
    public enum Edge: Equatable, Sendable {
        case pressed(ControllerButton)
        case released(ControllerButton)
    }

    public private(set) var pressed: Set<ControllerButton> = []

    public init() {}

    public mutating func update(_ now: Set<ControllerButton>) -> [Edge] {
        let down = now.subtracting(pressed).sorted { $0.rawValue < $1.rawValue }.map(Edge.pressed)
        let up = pressed.subtracting(now).sorted { $0.rawValue < $1.rawValue }.map(Edge.released)
        pressed = now
        return up + down
    }

    /// Release everything (e.g. on disconnect) so no key stays stuck down.
    public mutating func reset() -> [Edge] {
        update([])
    }
}
