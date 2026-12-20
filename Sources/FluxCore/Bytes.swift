import Foundation

/// Errors raised by the flux library.
public struct FluxError: Error, CustomStringConvertible, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

/// Sequential reader over a byte array. Reading past the end yields zeroes
/// and leaves the reader at EOF.
public struct ByteReader {
    public let data: [UInt8]
    public var pos: Int

    public init(_ data: [UInt8], at pos: Int = 0) {
        self.data = data
        self.pos = pos
    }

    public var eof: Bool { pos >= data.count }

    public mutating func read8() -> Int {
        defer { pos += 1 }
        return pos < data.count ? Int(data[pos]) : 0
    }

    public mutating func readLe16() -> Int { let a = read8(); return a | (read8() << 8) }
    public mutating func readBe16() -> Int { let a = read8(); return (a << 8) | read8() }
    public mutating func readLe32() -> Int { let a = readLe16(); return a | (readLe16() << 16) }
    public mutating func readBe32() -> Int { let a = readBe16(); return (a << 16) | readBe16() }
    public mutating func skip(_ count: Int) { pos += count }

    public mutating func read(_ count: Int) -> [UInt8] {
        defer { pos += count }
        return data.padded(from: pos, count: count)
    }
}

/// Append-only byte writer.
public struct ByteWriter {
    public var data: [UInt8] = []
    public init() {}

    public var pos: Int { data.count }

    public mutating func write8(_ v: Int) { data.append(UInt8(truncatingIfNeeded: v)) }
    public mutating func writeLe16(_ v: Int) { write8(v); write8(v >> 8) }
    public mutating func writeBe16(_ v: Int) { write8(v >> 8); write8(v) }
    public mutating func writeLe32(_ v: Int) { writeLe16(v); writeLe16(v >> 16) }
    public mutating func writeBe32(_ v: Int) { writeBe16(v >> 16); writeBe16(v) }
    public mutating func write(_ bytes: [UInt8]) { data.append(contentsOf: bytes) }
    public mutating func pad(_ count: Int, with value: UInt8 = 0) {
        data.append(contentsOf: repeatElement(value, count: count))
    }
}

extension Array where Element == UInt8 {
    /// Returns `count` bytes starting at `from`, zero-padded if the array is
    /// too short.
    public func padded(from: Int, count: Int) -> [UInt8] {
        guard count > 0 else { return [] }
        let start = Swift.min(Swift.max(from, 0), self.count)
        let end = Swift.min(start + count, self.count)
        var out = Array(self[start..<end])
        if out.count < count {
            out.append(contentsOf: repeatElement(0, count: count - out.count))
        }
        return out
    }

    /// Expands bytes into bits, most significant bit first.
    public func toBits() -> [Bool] {
        var bits: [Bool] = []
        bits.reserveCapacity(count * 8)
        for b in self {
            for i in 0..<8 { bits.append(b & (0x80 >> UInt8(i)) != 0) }
        }
        return bits
    }
}

extension Array where Element == Bool {
    /// Packs bits into bytes, most significant bit first, zero-padding the
    /// final byte.
    public func toBytes() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: (count + 7) / 8)
        for (i, bit) in enumerated() where bit {
            out[i >> 3] |= 0x80 >> UInt8(i & 7)
        }
        return out
    }

    /// Interprets the bits as a big-endian unsigned integer.
    public func toUInt64() -> UInt64 {
        reduce(UInt64(0)) { ($0 << 1) | ($1 ? 1 : 0) }
    }
}
