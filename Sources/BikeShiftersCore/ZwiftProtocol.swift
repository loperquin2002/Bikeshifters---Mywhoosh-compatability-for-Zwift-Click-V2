import Foundation

/// Zwift controller BLE protocol (Click, Click v2, Ride, Play), as reverse-engineered by the
/// open-source BikeControl (formerly SwiftControl) and qdomyos-zwift projects.
public enum ZwiftProtocol {
    // MARK: GATT

    /// Bluetooth SIG company identifier for Zwift, found in manufacturer data.
    public static let companyID: UInt16 = 0x094A
    /// Service used by Ride / Click v2 firmware (16-bit SIG UUID 0xFC82).
    public static let rideServiceUUID = "FC82"
    /// Service used by older Click / Play firmware.
    public static let legacyServiceUUID = "00000001-19CA-4651-86E5-FA29DCDD09D1"
    /// Notifications: button events, battery.
    public static let asyncCharacteristicUUID = "00000002-19CA-4651-86E5-FA29DCDD09D1"
    /// Write-without-response: commands to the controller.
    public static let syncRxCharacteristicUUID = "00000003-19CA-4651-86E5-FA29DCDD09D1"
    /// Indications: command responses.
    public static let syncTxCharacteristicUUID = "00000004-19CA-4651-86E5-FA29DCDD09D1"

    // MARK: Handshake

    public static let rideOn: [UInt8] = Array("RideOn".utf8) // 52 69 64 65 4F 6E
    /// Suffix the Click v2 echoes after "RideOn" (and which BikeControl sends in split mode).
    public static let clickV2StartSuffix: [UInt8] = [0x02, 0x03]
    /// Sent after "RideOn" when the controller has been unlocked by the Zwift app.
    public static let unlockedFollowUp: [UInt8] = [0xFF, 0x04, 0x00]

    public enum HandshakeMode: String, Codable, CaseIterable, Sendable {
        /// "RideOn 02 03" – BikeControl's default for each Click v2 puck. Right puck works;
        /// the left puck stays locked to Zwift unless it was unlocked recently.
        case clickV2Split
        /// "RideOn" then "FF 04 00" – for a controller unlocked through the Zwift app (lasts ~24 h).
        case unlockedByZwift
        /// Plain "RideOn" – Zwift Ride and older firmware.
        case plain

        public var label: String {
            switch self {
            case .clickV2Split: "Click v2 (default)"
            case .unlockedByZwift: "Unlocked by Zwift app"
            case .plain: "Plain RideOn (Ride / older)"
            }
        }

        public var packets: [[UInt8]] {
            switch self {
            case .clickV2Split: [rideOn + clickV2StartSuffix]
            case .unlockedByZwift: [rideOn, unlockedFollowUp]
            case .plain: [rideOn]
            }
        }
    }

    // MARK: Advertising

    public enum DeviceType: UInt8, Sendable {
        case playRight = 0x02
        case playLeft = 0x03
        case rideRight = 0x07
        case rideLeft = 0x08
        case click = 0x09
        case clickV2Right = 0x0A
        case clickV2Left = 0x0B
        case playFW2 = 0x0E

        public var label: String {
            switch self {
            case .playRight: "Zwift Play (right)"
            case .playLeft: "Zwift Play (left)"
            case .rideRight: "Zwift Ride (right)"
            case .rideLeft: "Zwift Ride (left)"
            case .click: "Zwift Click"
            case .clickV2Right: "Zwift Click v2 (right)"
            case .clickV2Left: "Zwift Click v2 (left)"
            case .playFW2: "Zwift Play"
            }
        }

        public var isClickV2: Bool { self == .clickV2Left || self == .clickV2Right }
    }

    /// Parse CoreBluetooth's manufacturer data (2-byte little-endian company ID, then payload).
    /// Returns nil unless it's Zwift data. The device type is nil for unknown type bytes.
    public static func parseManufacturerData(_ data: [UInt8]) -> (type: DeviceType?, rawType: UInt8)? {
        guard data.count >= 3 else { return nil }
        let company = UInt16(data[0]) | UInt16(data[1]) << 8
        guard company == companyID else { return nil }
        return (DeviceType(rawValue: data[2]), data[2])
    }

    // MARK: Messages

    public enum Opcode: UInt8, Sendable {
        case playNotification = 0x07
        case emptyFrame = 0x15
        case batteryNotification = 0x19
        case batteryStatus = 0x1A
        case controllerNotification = 0x23
        case logData = 0x2A
        case clickNotification = 0x37
        case getResponse = 0x3C
        case statusResponse = 0x3E
        case rideOn = 0x52
        case vendorMessage = 0xFF
    }

    public enum Message: Equatable, Sendable {
        /// The full set of buttons currently held down.
        case buttons(Set<ControllerButton>)
        case battery(Int)
        /// The controller echoed the handshake.
        case handshakeAccepted
        /// Recognised but not interesting (idle frames, logs, status responses…).
        case ignored(UInt8)
        case unknown([UInt8])
    }

    public static func decode(_ packet: [UInt8]) -> Message {
        guard let first = packet.first else { return .unknown(packet) }
        if packet.starts(with: rideOn) { return .handshakeAccepted }
        let body = packet.dropFirst()

        switch Opcode(rawValue: first) {
        case .controllerNotification:
            guard let buttons = decodeRideButtons(body) else { return .unknown(packet) }
            return .buttons(buttons)
        case .clickNotification:
            guard let buttons = decodeClickV1Buttons(body) else { return .unknown(packet) }
            return .buttons(buttons)
        case .batteryNotification:
            // BatteryNotification { uint32 newPercLevel = 2; }
            let fields = (try? ProtobufReader.fields(in: body)) ?? []
            guard let level = fields.first(where: { $0.number == 2 })?.value.varint else { return .unknown(packet) }
            return .battery(Int(level))
        case .some(let op):
            return .ignored(op.rawValue)
        case nil:
            return .unknown(packet)
        }
    }

    /// `RideKeyPadStatus { uint32 buttonMap = 1; repeated RideAnalogKeyPress analogPaddles = 3; }`
    /// buttonMap is active-low: bit cleared = pressed. Analog paddles (Ride only) are ignored.
    public static func decodeRideButtons<C: Collection>(_ body: C) -> Set<ControllerButton>? where C.Element == UInt8 {
        guard let fields = try? ProtobufReader.fields(in: body),
              let map = fields.first(where: { $0.number == 1 })?.value.varint
        else { return nil }
        let buttonMap = UInt32(truncatingIfNeeded: map)
        return Set(ControllerButton.rideButtons.filter { button in
            buttonMap & button.rideMask! == 0
        })
    }

    /// `ClickKeyPadStatus { PlayButtonStatus buttonPlus = 1; PlayButtonStatus buttonMinus = 2; }`
    /// where ON = 0 (pressed) and OFF = 1. Proto3 omits default (0) values, so a missing field means pressed.
    public static func decodeClickV1Buttons<C: Collection>(_ body: C) -> Set<ControllerButton>? where C.Element == UInt8 {
        guard let fields = try? ProtobufReader.fields(in: body) else { return nil }
        func isPressed(_ number: Int) -> Bool {
            (fields.first { $0.number == number }?.value.varint ?? 0) == 0
        }
        var pressed: Set<ControllerButton> = []
        if isPressed(1) { pressed.insert(.clickPlus) }
        if isPressed(2) { pressed.insert(.clickMinus) }
        return pressed
    }
}

public extension Collection where Element == UInt8 {
    var hexString: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
