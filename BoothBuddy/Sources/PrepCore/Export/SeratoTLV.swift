import Foundation

/// Serato's tag-length-value format, used by `database V2` and `.crate` files:
/// a 4-byte ASCII tag, a 4-byte big-endian length, then the payload. Tags starting
/// with `o` hold nested records; `t`/`p` hold UTF-16BE text; `u` a UInt32; `b` a byte.
public enum SeratoTLV {
    public struct Record: Equatable, Sendable {
        public var tag: String
        public var payload: [UInt8]
        public init(tag: String, payload: [UInt8]) { self.tag = tag; self.payload = payload }
    }

    public enum ParseError: Error, Equatable { case truncated(offset: Int), badTag(offset: Int) }

    public static func parse(_ bytes: [UInt8]) throws -> [Record] {
        var records: [Record] = []
        var i = 0
        while i < bytes.count {
            guard i + 8 <= bytes.count else { throw ParseError.truncated(offset: i) }
            let tagBytes = bytes[i..<i + 4]
            guard tagBytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }),
                  let tag = String(bytes: tagBytes, encoding: .ascii) else { throw ParseError.badTag(offset: i) }
            let length = Int(bytes[i + 4]) << 24 | Int(bytes[i + 5]) << 16 | Int(bytes[i + 6]) << 8 | Int(bytes[i + 7])
            let start = i + 8
            guard length >= 0, start + length <= bytes.count else { throw ParseError.truncated(offset: i) }
            records.append(Record(tag: tag, payload: Array(bytes[start..<start + length])))
            i = start + length
        }
        return records
    }

    public static func encode(_ tag: String, _ payload: [UInt8]) -> [UInt8] {
        precondition(tag.utf8.count == 4, "Serato tags are four ASCII characters")
        let n = UInt32(payload.count)
        return Array(tag.utf8) + [UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + payload
    }

    public static func text(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        for unit in s.utf16 { out.append(UInt8(unit >> 8)); out.append(UInt8(unit & 0xFF)) }
        return out
    }

    public static func decodeText(_ payload: [UInt8]) -> String {
        var units: [UInt16] = []
        var i = 0
        while i + 1 < payload.count { units.append(UInt16(payload[i]) << 8 | UInt16(payload[i + 1])); i += 2 }
        while units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }

    public static func decodeUInt32(_ payload: [UInt8]) -> UInt32? {
        guard payload.count == 4 else { return nil }
        return UInt32(payload[0]) << 24 | UInt32(payload[1]) << 16 | UInt32(payload[2]) << 8 | UInt32(payload[3])
    }
}
