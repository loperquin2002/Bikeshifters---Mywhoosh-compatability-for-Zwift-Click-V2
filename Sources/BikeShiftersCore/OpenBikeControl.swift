import Foundation

/// The OpenBikeControl wire protocol (https://github.com/OpenBikeControl/openbikecontrol-protocol, v1).
/// We play the *device*: the trainer app (MyWhoosh) discovers us over Bonjour and connects over TCP.
public enum OpenBikeControl {
    public static let bonjourType = "_openbikecontrol._tcp"
    public static let serviceUUID = "d273f680-d548-419d-b9d1-fa0472345229"
    /// BikeControl's port. Apps read the real port from Bonjour, so this is only a preference.
    public static let preferredPort: UInt16 = 36867

    public enum MessageType {
        public static let buttonState: UInt8 = 0x01
        public static let haptic: UInt8 = 0x03
        public static let appInfo: UInt8 = 0x04
    }

    /// Actions a button can trigger. Raw values are the protocol's button IDs.
    public enum Action: UInt8, Codable, CaseIterable, Hashable, Sendable {
        case shiftUp = 0x01, shiftDown = 0x02
        case steerLeft = 0x18, steerRight = 0x19
        case up = 0x10, down = 0x11, left = 0x12, right = 0x13
        case select = 0x14, back = 0x15, menu = 0x16, home = 0x17
        case cameraView = 0x40, hudToggle = 0x44, mapToggle = 0x45
        case emote = 0x20, uTurn = 0x37, powerUp = 0x50
        case increaseDifficulty = 0x30, decreaseDifficulty = 0x31
        case skipInterval = 0x32, pause = 0x33, resume = 0x34, lap = 0x35

        public var label: String {
            switch self {
            case .shiftUp: "Shift up"
            case .shiftDown: "Shift down"
            case .steerLeft: "Steer left"
            case .steerRight: "Steer right"
            case .up: "Menu up"
            case .down: "Menu down"
            case .left: "Left / look left"
            case .right: "Right / look right"
            case .select: "Select / confirm"
            case .back: "Back / cancel"
            case .menu: "Open menu"
            case .home: "Home screen"
            case .cameraView: "Change camera"
            case .hudToggle: "Show / hide UI"
            case .mapToggle: "Show / hide map"
            case .emote: "Emote"
            case .uTurn: "U-turn"
            case .powerUp: "Power-up"
            case .increaseDifficulty: "Increase difficulty"
            case .decreaseDifficulty: "Decrease difficulty"
            case .skipInterval: "Skip interval"
            case .pause: "Pause"
            case .resume: "Resume"
            case .lap: "Lap"
            }
        }

        /// The action equivalent to one of MyWhoosh's keyboard shortcuts, used to carry over
        /// mappings saved before OpenBikeControl mode existed.
        public init?(equivalentTo combo: KeyCombo) {
            guard combo.modifiers.isEmpty else { return nil }
            switch KeyCodes.name(for: combo.keyCode) {
            case "K": self = .shiftUp
            case "I": self = .shiftDown
            case "A", "←": self = .steerLeft
            case "D", "→": self = .steerRight
            case "H": self = .hudToggle
            case "1", "2", "3", "4", "5", "6", "7": self = .emote
            default: return nil
            }
        }
    }

    public struct Change: Equatable, Sendable {
        public var action: Action
        public var pressed: Bool
        public init(_ action: Action, pressed: Bool) {
            self.action = action
            self.pressed = pressed
        }
    }

    public static func encode(_ changes: [Change]) -> [UInt8] {
        [MessageType.buttonState] + changes.flatMap { [$0.action.rawValue, $0.pressed ? 0x01 : 0x00] }
    }

    /// Takes as many queued changes as fit in one message: each action at most once, in order, so
    /// several buttons share a message but a press and its release never do.
    public static func nextBatch(from queue: inout [Change]) -> [Change] {
        var seen: Set<Action> = []
        let batch = Array(queue.prefix { seen.insert($0.action).inserted })
        queue.removeFirst(batch.count)
        return batch
    }

    /// What the connected app told us about itself. Optional in the protocol.
    public struct AppInfo: Equatable, Sendable {
        public var appID: String
        public var version: String
        /// Empty means "supports every button".
        public var buttonIDs: [UInt8]

        public init(appID: String, version: String, buttonIDs: [UInt8]) {
            self.appID = appID
            self.version = version
            self.buttonIDs = buttonIDs
        }

        public func supports(_ action: Action) -> Bool {
            buttonIDs.isEmpty || buttonIDs.contains(action.rawValue)
        }
    }

    public enum Incoming: Equatable, Sendable {
        case appInfo(AppInfo)
        case haptic
        /// Unknown data: the stream has no framing, so the rest of the buffer is dropped.
        case unknown([UInt8])
    }

    /// Reassembles messages from the app out of arbitrarily split or merged TCP chunks.
    public struct StreamParser: Sendable {
        private var buffer: [UInt8] = []
        public init() {}

        public mutating func append(_ bytes: [UInt8]) -> [Incoming] {
            buffer += bytes
            var out: [Incoming] = []
            while let type = buffer.first {
                switch type {
                case MessageType.haptic:
                    guard buffer.count >= 4 else { return out }
                    buffer.removeFirst(4)
                    out.append(.haptic)
                case MessageType.appInfo:
                    if buffer.count >= 2, buffer[1] != 0x01 { out.append(dropAll()); continue }
                    guard let (info, length) = Self.parseAppInfo(buffer) else { return out }
                    buffer.removeFirst(length)
                    out.append(.appInfo(info))
                default:
                    out.append(dropAll())
                }
            }
            return out
        }

        private mutating func dropAll() -> Incoming {
            defer { buffer.removeAll() }
            return .unknown(buffer)
        }

        /// `[04][version][idLen][id…][verLen][ver…][count][ids…]`; nil while incomplete.
        private static func parseAppInfo(_ b: [UInt8]) -> (AppInfo, Int)? {
            var i = 2
            func block() -> [UInt8]? {
                guard i < b.count else { return nil }
                let end = i + 1 + Int(b[i])
                guard end <= b.count else { return nil }
                defer { i = end }
                return Array(b[(i + 1)..<end])
            }
            guard let id = block(), let version = block(), let buttons = block() else { return nil }
            return (AppInfo(appID: String(decoding: id, as: UTF8.self),
                            version: String(decoding: version, as: UTF8.self), buttonIDs: buttons), i)
        }
    }
}
