import Foundation

/// Every button the Zwift controller protocol can report. The Click v2 uses a subset of the
/// Zwift Ride button map; the rest are kept so a Ride (or a firmware surprise) still works.
public enum ControllerButton: String, Codable, CodingKeyRepresentable, CaseIterable, Hashable, Sendable {
    // Zwift Click v2 – left puck
    case navigationUp, navigationLeft, navigationRight, navigationDown
    case shiftUpLeft          // the "−" button on the Click v2 left puck
    // Zwift Click v2 – right puck
    case y, z, a, b
    case shiftUpRight         // the "+" button on the Click v2 right puck
    // Zwift Ride only
    case shiftDownLeft, shiftDownRight, powerUpLeft, powerUpRight, onOffLeft, onOffRight
    // Zwift Click (v1)
    case clickPlus, clickMinus

    /// The bit in the Ride/Click v2 `RideKeyPadStatus.buttonMap` field. Bits are active-low:
    /// a 0 bit means the button is pressed.
    public var rideMask: UInt32? {
        switch self {
        case .navigationLeft:  0x00001
        case .navigationUp:    0x00002
        case .navigationRight: 0x00004
        case .navigationDown:  0x00008
        case .a:               0x00010
        case .b:               0x00020
        case .y:               0x00040
        case .z:               0x00080
        case .shiftUpLeft:     0x00100
        case .shiftDownLeft:   0x00200
        case .powerUpLeft:     0x00400
        case .onOffLeft:       0x00800
        case .shiftUpRight:    0x01000
        case .shiftDownRight:  0x02000
        case .powerUpRight:    0x04000
        case .onOffRight:      0x08000
        case .clickPlus, .clickMinus: nil
        }
    }

    public static let rideButtons: [ControllerButton] = allCases.filter { $0.rideMask != nil }

    /// Buttons physically present on a Zwift Click v2, in on-device layout order.
    public static let clickV2Buttons: [ControllerButton] = [
        .navigationUp, .navigationLeft, .navigationRight, .navigationDown, .shiftUpLeft,
        .y, .z, .a, .b, .shiftUpRight,
    ]

    public var displayName: String {
        switch self {
        case .navigationUp: "Left ▲"
        case .navigationLeft: "Left ◀"
        case .navigationRight: "Left ▶"
        case .navigationDown: "Left ▼"
        case .shiftUpLeft: "Left − (minus)"
        case .y: "Right Y"
        case .z: "Right Z"
        case .a: "Right A"
        case .b: "Right B"
        case .shiftUpRight: "Right + (plus)"
        case .shiftDownLeft: "Ride: left shift down"
        case .shiftDownRight: "Ride: right shift down"
        case .powerUpLeft: "Ride: left power-up"
        case .powerUpRight: "Ride: right power-up"
        case .onOffLeft: "Ride: left on/off"
        case .onOffRight: "Ride: right on/off"
        case .clickPlus: "Click v1 +"
        case .clickMinus: "Click v1 −"
        }
    }
}
