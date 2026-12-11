import Foundation

/// A Bluetooth GATT UUID in its full 128-bit form, as Direct Connect puts it on the wire.
public struct GATTUUID: Hashable, Sendable, CustomStringConvertible {
    /// 16 bytes, big-endian.
    public let bytes: [UInt8]

    private static let baseSuffix: [UInt8] = [0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0x80, 0x5F, 0x9B, 0x34, 0xFB]

    public init(short: UInt16) {
        bytes = [0, 0, UInt8(short >> 8), UInt8(short & 0xFF)] + Self.baseSuffix
    }

    /// From 2, 4 or 16 big-endian bytes (the forms CoreBluetooth's `CBUUID.data` produces).
    public init?(bytes: [UInt8]) {
        switch bytes.count {
        case 2: self.bytes = [0, 0] + bytes + Self.baseSuffix
        case 4: self.bytes = bytes + Self.baseSuffix
        case 16: self.bytes = bytes
        default: return nil
        }
    }

    /// The 16-bit form, for UUIDs built on the Bluetooth base UUID.
    public var short: UInt16? {
        guard bytes[0] == 0, bytes[1] == 0, Array(bytes[4...]) == Self.baseSuffix else { return nil }
        return UInt16(bytes[2]) << 8 | UInt16(bytes[3])
    }

    public var description: String {
        if let short { return String(format: "%04X", short) }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let cuts = [8, 12, 16, 20]
        var out = ""
        for (i, ch) in hex.enumerated() {
            if cuts.contains(i) { out.append("-") }
            out.append(ch)
        }
        return out
    }
}

/// Wahoo Direct Connect ("DirCon"): Bluetooth GATT tunnelled over TCP and found through Bonjour.
/// We play the *device*: MyWhoosh discovers us and treats us as a smart trainer.
public enum DirCon {
    public static let bonjourType = "_wahoo-fitness-tnp._tcp"
    public static let preferredPort: UInt16 = 36866
    static let version: UInt8 = 1
    static let headerLength = 6

    public enum MessageID {
        public static let discoverServices: UInt8 = 0x01
        public static let discoverCharacteristics: UInt8 = 0x02
        public static let read: UInt8 = 0x03
        public static let write: UInt8 = 0x04
        public static let enableNotifications: UInt8 = 0x05
        public static let notification: UInt8 = 0x06
        /// Purpose unknown; real devices answer it with an empty success.
        public static let unknown07: UInt8 = 0x07
    }

    public enum ResponseCode {
        public static let success: UInt8 = 0x00
        public static let unknownMessageType: UInt8 = 0x01
        public static let unexpectedError: UInt8 = 0x02
        public static let serviceNotFound: UInt8 = 0x03
        public static let characteristicNotFound: UInt8 = 0x04
        public static let operationNotSupported: UInt8 = 0x05
        public static let writeFailed: UInt8 = 0x06
        public static let unknownProtocol: UInt8 = 0x07
    }

    /// `[version][id][sequence][response code][length, 2 bytes big-endian][payload…]`
    public struct Message: Equatable, Sendable {
        public var id: UInt8
        public var sequence: UInt8
        public var responseCode: UInt8
        public var payload: [UInt8]

        public init(id: UInt8, sequence: UInt8, responseCode: UInt8 = ResponseCode.success, payload: [UInt8] = []) {
            self.id = id
            self.sequence = sequence
            self.responseCode = responseCode
            self.payload = payload
        }

        public var encoded: [UInt8] {
            [DirCon.version, id, sequence, responseCode, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)] + payload
        }

        /// A characteristic value pushed to the app without it asking.
        public static func notification(_ uuid: GATTUUID, _ value: [UInt8]) -> Message {
            Message(id: MessageID.notification, sequence: 0, payload: uuid.bytes + value)
        }
    }

    /// Reassembles messages out of arbitrarily split or merged TCP chunks.
    public struct StreamParser: Sendable {
        private var buffer: [UInt8] = []
        /// Set once the stream stops looking like Direct Connect; the connection should be dropped.
        public private(set) var isCorrupt = false
        public init() {}

        public mutating func append(_ bytes: [UInt8]) -> [Message] {
            guard !isCorrupt else { return [] }
            buffer += bytes
            var out: [Message] = []
            while buffer.count >= DirCon.headerLength {
                guard buffer[0] == DirCon.version else {
                    isCorrupt = true
                    buffer.removeAll()
                    break
                }
                let length = Int(buffer[4]) << 8 | Int(buffer[5])
                let total = DirCon.headerLength + length
                guard buffer.count >= total else { break }
                out.append(Message(id: buffer[1], sequence: buffer[2], responseCode: buffer[3],
                                   payload: Array(buffer[DirCon.headerLength..<total])))
                buffer.removeFirst(total)
            }
            return out
        }
    }

    public struct Properties: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let read = Properties(rawValue: 0x01)
        public static let write = Properties(rawValue: 0x02)
        public static let notify = Properties(rawValue: 0x04)
        public static let indicate = Properties(rawValue: 0x08)
    }

    public struct Characteristic: Equatable, Sendable {
        public var uuid: GATTUUID
        public var properties: Properties
        public init(uuid: GATTUUID, properties: Properties) {
            self.uuid = uuid
            self.properties = properties
        }
    }

    public struct Service: Equatable, Sendable {
        public var uuid: GATTUUID
        public var characteristics: [Characteristic]
        public init(uuid: GATTUUID, characteristics: [Characteristic]) {
            self.uuid = uuid
            self.characteristics = characteristics
        }
    }

    /// What a request asks the real trainer to do, beyond the reply itself.
    public enum Effect: Equatable, Sendable {
        case write(GATTUUID, [UInt8])
        case subscribe(GATTUUID, Bool)
    }

    /// Answers one request from the app against the trainer's GATT table. Error replies carry no payload.
    /// `read` returns the current value of a readable characteristic, or nil if it isn't known.
    public static func respond(to request: Message, services: [Service],
                               read: (GATTUUID) -> [UInt8]?) -> (reply: Message, effect: Effect?) {
        func reply(_ code: UInt8, _ payload: [UInt8] = []) -> Message {
            Message(id: request.id, sequence: request.sequence, responseCode: code, payload: payload)
        }
        func uuid() -> GATTUUID? {
            request.payload.count >= 16 ? GATTUUID(bytes: Array(request.payload[..<16])) : nil
        }
        func characteristic(_ uuid: GATTUUID) -> Characteristic? {
            services.lazy.flatMap(\.characteristics).first { $0.uuid == uuid }
        }
        let rest = Array(request.payload.dropFirst(16))

        switch request.id {
        case MessageID.discoverServices:
            return (reply(ResponseCode.success, services.flatMap(\.uuid.bytes)), nil)

        case MessageID.discoverCharacteristics:
            guard let id = uuid(), let service = services.first(where: { $0.uuid == id }) else {
                return (reply(ResponseCode.serviceNotFound), nil)
            }
            let list = service.characteristics.flatMap { $0.uuid.bytes + [$0.properties.rawValue] }
            return (reply(ResponseCode.success, id.bytes + list), nil)

        case MessageID.read:
            guard let id = uuid(), let ch = characteristic(id) else {
                return (reply(ResponseCode.characteristicNotFound), nil)
            }
            guard ch.properties.contains(.read), let value = read(id) else {
                return (reply(ResponseCode.operationNotSupported), nil)
            }
            return (reply(ResponseCode.success, id.bytes + value), nil)

        case MessageID.write:
            guard let id = uuid(), let ch = characteristic(id) else {
                return (reply(ResponseCode.characteristicNotFound), nil)
            }
            guard ch.properties.contains(.write) else {
                return (reply(ResponseCode.operationNotSupported), nil)
            }
            return (reply(ResponseCode.success, id.bytes), .write(id, rest))

        case MessageID.enableNotifications:
            guard let id = uuid(), let ch = characteristic(id) else {
                return (reply(ResponseCode.characteristicNotFound), nil)
            }
            guard !ch.properties.isDisjoint(with: [.notify, .indicate]) else {
                return (reply(ResponseCode.operationNotSupported), nil)
            }
            return (reply(ResponseCode.success, id.bytes), .subscribe(id, rest.first.map { $0 != 0 } ?? true))

        case MessageID.unknown07:
            return (reply(ResponseCode.success), nil)

        default:
            return (reply(ResponseCode.unknownMessageType), nil)
        }
    }
}
