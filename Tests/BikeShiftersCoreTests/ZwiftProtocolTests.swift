import Foundation
import Testing
@testable import BikeShiftersCore

/// Protobuf varint encoder for building test packets.
private func varint(_ value: UInt64) -> [UInt8] {
    var v = value, out: [UInt8] = []
    repeat {
        var byte = UInt8(v & 0x7F)
        v >>= 7
        if v != 0 { byte |= 0x80 }
        out.append(byte)
    } while v != 0
    return out
}

/// A 0x23 controller notification with the given buttons held (active-low bitmap).
private func ridePacket(pressed: [ControllerButton]) -> [UInt8] {
    var map: UInt32 = 0xFFFF_FFFF
    for button in pressed { map &= ~button.rideMask! }
    return [0x23, 0x08] + varint(UInt64(map))
}

@Suite struct ZwiftProtocolTests {
    @Test func allReleasedFrameDecodesToNoButtons() {
        // The idle frame quoted by BikeControl.
        #expect(ZwiftProtocol.decode([0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]) == .buttons([]))
    }

    @Test func plusButtonOnRightPuck() {
        #expect(ZwiftProtocol.decode(ridePacket(pressed: [.shiftUpRight])) == .buttons([.shiftUpRight]))
    }

    @Test func multipleButtonsAtOnce() {
        let held: Set<ControllerButton> = [.navigationLeft, .shiftUpLeft, .b]
        #expect(ZwiftProtocol.decode(ridePacket(pressed: Array(held))) == .buttons(held))
    }

    @Test func everyRideMaskIsDistinctAndRoundTrips() {
        let masks = ControllerButton.rideButtons.map { $0.rideMask! }
        #expect(Set(masks).count == masks.count)
        for button in ControllerButton.rideButtons {
            #expect(ZwiftProtocol.decode(ridePacket(pressed: [button])) == .buttons([button]))
        }
    }

    @Test func rideFrameWithAnalogPaddlesStillDecodesButtons() {
        // field 3: RideAnalogKeyPress { location = 0, value = sint32(-100) }
        let analog: [UInt8] = [0x1A, 0x05, 0x08, 0x00, 0x10] + varint(199)
        let packet = ridePacket(pressed: [.a]) + analog
        #expect(ZwiftProtocol.decode(packet) == .buttons([.a]))
    }

    @Test func clickV1Notification() {
        // Plus pressed (field omitted = ON = 0), minus released (OFF = 1).
        #expect(ZwiftProtocol.decode([0x37, 0x10, 0x01]) == .buttons([.clickPlus]))
        #expect(ZwiftProtocol.decode([0x37, 0x08, 0x01, 0x10, 0x01]) == .buttons([]))
        #expect(ZwiftProtocol.decode([0x37, 0x08, 0x00, 0x10, 0x00]) == .buttons([.clickPlus, .clickMinus]))
    }

    @Test func batteryNotification() {
        #expect(ZwiftProtocol.decode([0x19, 0x10, 0x4B]) == .battery(75))
    }

    @Test func handshakeEcho() {
        #expect(ZwiftProtocol.decode(ZwiftProtocol.rideOn + [0x02, 0x03, 0xAA, 0xBB]) == .handshakeAccepted)
    }

    @Test func ignoredAndUnknown() {
        #expect(ZwiftProtocol.decode([0x15]) == .ignored(0x15))
        #expect(ZwiftProtocol.decode([0xFF, 0x03, 0x01]) == .ignored(0xFF))
        #expect(ZwiftProtocol.decode([0x99, 0x01]) == .unknown([0x99, 0x01]))
        #expect(ZwiftProtocol.decode([0x23, 0x08]) == .unknown([0x23, 0x08])) // truncated varint
        #expect(ZwiftProtocol.decode([]) == .unknown([]))
    }

    @Test func handshakePackets() {
        #expect(ZwiftProtocol.HandshakeMode.clickV2Split.packets == [[0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03]])
        #expect(ZwiftProtocol.HandshakeMode.unlockedByZwift.packets == [[0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E], [0xFF, 0x04, 0x00]])
    }

    @Test func manufacturerData() {
        #expect(ZwiftProtocol.parseManufacturerData([0x4A, 0x09, 0x0A, 0x01])?.type == .clickV2Right)
        #expect(ZwiftProtocol.parseManufacturerData([0x4A, 0x09, 0x0B])?.type == .clickV2Left)
        #expect(ZwiftProtocol.parseManufacturerData([0x4A, 0x09, 0x42])?.rawType == 0x42)
        #expect(ZwiftProtocol.parseManufacturerData([0x4A, 0x09, 0x42])?.type == nil)
        #expect(ZwiftProtocol.parseManufacturerData([0x4C, 0x00, 0x0A]) == nil) // Apple, not Zwift
        #expect(ZwiftProtocol.parseManufacturerData([0x4A, 0x09]) == nil)
    }
}

@Suite struct ProtobufReaderTests {
    @Test func decodesAllWireTypes() throws {
        let data: [UInt8] = [0x08, 0x96, 0x01,             // 1: varint 150
                             0x12, 0x02, 0xAB, 0xCD,       // 2: bytes
                             0x1D, 0x01, 0x00, 0x00, 0x00, // 3: fixed32 1
                             0x21] + [UInt8](repeating: 0, count: 8) // 4: fixed64 0
        let fields = try ProtobufReader.fields(in: data)
        #expect(fields.map(\.number) == [1, 2, 3, 4])
        #expect(fields[0].value == .varint(150))
        #expect(fields[1].value == .bytes([0xAB, 0xCD]))
        #expect(fields[2].value == .fixed32(1))
        #expect(fields[3].value == .fixed64(0))
    }

    @Test func truncatedLengthDelimitedThrows() {
        #expect(throws: ProtobufReader.DecodeError.truncated) {
            try ProtobufReader.fields(in: [0x12, 0x05, 0x01])
        }
    }

    @Test func zigZag() {
        #expect(zigZagDecode(0) == 0)
        #expect(zigZagDecode(1) == -1)
        #expect(zigZagDecode(2) == 1)
        #expect(zigZagDecode(199) == -100)
    }
}
