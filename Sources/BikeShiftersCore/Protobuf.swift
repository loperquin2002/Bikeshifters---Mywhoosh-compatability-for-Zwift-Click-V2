import Foundation

/// A minimal protobuf wire-format reader – just enough to decode Zwift's small controller messages
/// without pulling in SwiftProtobuf.
public struct ProtobufReader {
    public enum Value: Equatable, Sendable {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
    }

    public struct Field: Equatable, Sendable {
        public let number: Int
        public let value: Value
    }

    public enum DecodeError: Error, Equatable {
        case truncated
        case unsupportedWireType(Int)
    }

    private let bytes: [UInt8]
    private var index = 0

    public init<C: Collection>(_ data: C) where C.Element == UInt8 {
        self.bytes = Array(data)
    }

    /// Decode every top-level field in the buffer.
    public static func fields<C: Collection>(in data: C) throws -> [Field] where C.Element == UInt8 {
        var reader = ProtobufReader(data)
        var out: [Field] = []
        while let field = try reader.next() { out.append(field) }
        return out
    }

    public mutating func next() throws -> Field? {
        guard index < bytes.count else { return nil }
        let key = try readVarint()
        let number = Int(key >> 3)
        let wireType = Int(key & 0x7)
        switch wireType {
        case 0:
            return Field(number: number, value: .varint(try readVarint()))
        case 1:
            return Field(number: number, value: .fixed64(try readLittleEndian(8)))
        case 2:
            let length = Int(try readVarint())
            guard length >= 0, index + length <= bytes.count else { throw DecodeError.truncated }
            defer { index += length }
            return Field(number: number, value: .bytes(Array(bytes[index..<index + length])))
        case 5:
            return Field(number: number, value: .fixed32(UInt32(try readLittleEndian(4))))
        default:
            throw DecodeError.unsupportedWireType(wireType)
        }
    }

    private mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard index < bytes.count, shift < 64 else { throw DecodeError.truncated }
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
    }

    private mutating func readLittleEndian(_ count: Int) throws -> UInt64 {
        guard index + count <= bytes.count else { throw DecodeError.truncated }
        var result: UInt64 = 0
        for i in 0..<count { result |= UInt64(bytes[index + i]) << (8 * UInt64(i)) }
        index += count
        return result
    }
}

public extension ProtobufReader.Value {
    var varint: UInt64? { if case .varint(let v) = self { return v } else { return nil } }
    var bytes: [UInt8]? { if case .bytes(let b) = self { return b } else { return nil } }
}

/// Decode a protobuf zig-zag encoded signed integer (sint32/sint64).
@inlinable public func zigZagDecode(_ n: UInt64) -> Int64 {
    Int64(bitPattern: (n >> 1) ^ (0 &- (n & 1)))
}
