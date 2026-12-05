import Foundation

/// A decoded MessagePack value. Covers the subset NT4 uses plus maps and nil
/// so a decoder never chokes on a well-formed frame from the server.
public enum MPValue: Equatable, Sendable {
    case nil_
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case float(Float)
    case double(Double)
    case string(String)
    case binary([UInt8])
    case array([MPValue])
    case map([(MPValue, MPValue)])

    public static func == (lhs: MPValue, rhs: MPValue) -> Bool {
        switch (lhs, rhs) {
        case (.nil_, .nil_): return true
        case let (.bool(a), .bool(b)): return a == b
        case let (.int(a), .int(b)): return a == b
        case let (.uint(a), .uint(b)): return a == b
        case let (.int(a), .uint(b)), let (.uint(b), .int(a)): return a >= 0 && UInt64(a) == b
        case let (.float(a), .float(b)): return a == b
        case let (.double(a), .double(b)): return a == b
        case let (.string(a), .string(b)): return a == b
        case let (.binary(a), .binary(b)): return a == b
        case let (.array(a), .array(b)): return a == b
        case let (.map(a), .map(b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    /// Integer view of any integer encoding, nil if not an integer or out of range.
    public var int64: Int64? {
        switch self {
        case let .int(v): return v
        case let .uint(v): return v <= UInt64(Int64.max) ? Int64(v) : nil
        default: return nil
        }
    }

    /// Numeric view of any number encoding.
    public var doubleValue: Double? {
        switch self {
        case let .int(v): return Double(v)
        case let .uint(v): return Double(v)
        case let .float(v): return Double(v)
        case let .double(v): return v
        default: return nil
        }
    }
}

public enum MessagePackError: Error, Equatable {
    case truncated
    case unsupportedFormat(UInt8)
    case invalidUTF8
}

/// Minimal MessagePack encoder. Always picks the smallest encoding for integers,
/// which matches the NT4 spec's guidance on compact wire size.
public struct MessagePackWriter {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public mutating func writeNil() { bytes.append(0xC0) }

    public mutating func write(_ v: Bool) { bytes.append(v ? 0xC3 : 0xC2) }

    public mutating func write(_ v: Int64) {
        if v >= 0 {
            write(unsigned: UInt64(v))
        } else if v >= -32 {
            bytes.append(UInt8(bitPattern: Int8(v)))
        } else if v >= Int64(Int8.min) {
            bytes.append(0xD0); bytes.append(UInt8(bitPattern: Int8(v)))
        } else if v >= Int64(Int16.min) {
            bytes.append(0xD1); appendBE(UInt16(bitPattern: Int16(v)))
        } else if v >= Int64(Int32.min) {
            bytes.append(0xD2); appendBE(UInt32(bitPattern: Int32(v)))
        } else {
            bytes.append(0xD3); appendBE(UInt64(bitPattern: v))
        }
    }

    public mutating func write(_ v: Int) { write(Int64(v)) }

    public mutating func write(unsigned v: UInt64) {
        if v <= 0x7F {
            bytes.append(UInt8(v))
        } else if v <= UInt64(UInt8.max) {
            bytes.append(0xCC); bytes.append(UInt8(v))
        } else if v <= UInt64(UInt16.max) {
            bytes.append(0xCD); appendBE(UInt16(v))
        } else if v <= UInt64(UInt32.max) {
            bytes.append(0xCE); appendBE(UInt32(v))
        } else {
            bytes.append(0xCF); appendBE(v)
        }
    }

    public mutating func write(_ v: Double) {
        bytes.append(0xCB); appendBE(v.bitPattern)
    }

    public mutating func write(_ v: Float) {
        bytes.append(0xCA); appendBE(v.bitPattern)
    }

    public mutating func write(_ s: String) {
        let utf8 = Array(s.utf8)
        let n = utf8.count
        if n <= 31 {
            bytes.append(0xA0 | UInt8(n))
        } else if n <= Int(UInt8.max) {
            bytes.append(0xD9); bytes.append(UInt8(n))
        } else if n <= Int(UInt16.max) {
            bytes.append(0xDA); appendBE(UInt16(n))
        } else {
            bytes.append(0xDB); appendBE(UInt32(n))
        }
        bytes.append(contentsOf: utf8)
    }

    public mutating func write(binary b: [UInt8]) {
        let n = b.count
        if n <= Int(UInt8.max) {
            bytes.append(0xC4); bytes.append(UInt8(n))
        } else if n <= Int(UInt16.max) {
            bytes.append(0xC5); appendBE(UInt16(n))
        } else {
            bytes.append(0xC6); appendBE(UInt32(n))
        }
        bytes.append(contentsOf: b)
    }

    public mutating func writeArrayHeader(_ n: Int) {
        if n <= 15 {
            bytes.append(0x90 | UInt8(n))
        } else if n <= Int(UInt16.max) {
            bytes.append(0xDC); appendBE(UInt16(n))
        } else {
            bytes.append(0xDD); appendBE(UInt32(n))
        }
    }

    private mutating func appendBE<T: FixedWidthInteger>(_ v: T) {
        withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) }
    }
}

/// Minimal MessagePack decoder that reads consecutive values from one buffer,
/// as NT4 binary frames may carry several messages back to back.
public struct MessagePackReader {
    private let data: [UInt8]
    public private(set) var offset: Int = 0

    public init(_ data: [UInt8]) { self.data = data }
    public init(_ data: Data) { self.data = [UInt8](data) }

    public var isAtEnd: Bool { offset >= data.count }

    public mutating func read() throws -> MPValue {
        let b = try byte()
        switch b {
        case 0x00...0x7F: return .uint(UInt64(b))
        case 0x80...0x8F: return try readMap(Int(b & 0x0F))
        case 0x90...0x9F: return try readArray(Int(b & 0x0F))
        case 0xA0...0xBF: return try readString(Int(b & 0x1F))
        case 0xC0: return .nil_
        case 0xC2: return .bool(false)
        case 0xC3: return .bool(true)
        case 0xC4: return .binary(try take(Int(try be(UInt8.self))))
        case 0xC5: return .binary(try take(Int(try be(UInt16.self))))
        case 0xC6: return .binary(try take(Int(try be(UInt32.self))))
        case 0xCA: return .float(Float(bitPattern: try be(UInt32.self)))
        case 0xCB: return .double(Double(bitPattern: try be(UInt64.self)))
        case 0xCC: return .uint(UInt64(try be(UInt8.self)))
        case 0xCD: return .uint(UInt64(try be(UInt16.self)))
        case 0xCE: return .uint(UInt64(try be(UInt32.self)))
        case 0xCF: return .uint(try be(UInt64.self))
        case 0xD0: return .int(Int64(Int8(bitPattern: try be(UInt8.self))))
        case 0xD1: return .int(Int64(Int16(bitPattern: try be(UInt16.self))))
        case 0xD2: return .int(Int64(Int32(bitPattern: try be(UInt32.self))))
        case 0xD3: return .int(Int64(bitPattern: try be(UInt64.self)))
        case 0xD9: return try readString(Int(try be(UInt8.self)))
        case 0xDA: return try readString(Int(try be(UInt16.self)))
        case 0xDB: return try readString(Int(try be(UInt32.self)))
        case 0xDC: return try readArray(Int(try be(UInt16.self)))
        case 0xDD: return try readArray(Int(try be(UInt32.self)))
        case 0xDE: return try readMap(Int(try be(UInt16.self)))
        case 0xDF: return try readMap(Int(try be(UInt32.self)))
        case 0xE0...0xFF: return .int(Int64(Int8(bitPattern: b)))
        default: throw MessagePackError.unsupportedFormat(b)
        }
    }

    private mutating func byte() throws -> UInt8 {
        guard offset < data.count else { throw MessagePackError.truncated }
        defer { offset += 1 }
        return data[offset]
    }

    private mutating func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0, offset + n <= data.count else { throw MessagePackError.truncated }
        defer { offset += n }
        return Array(data[offset..<offset + n])
    }

    private mutating func be<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let raw = try take(MemoryLayout<T>.size)
        return raw.reduce(T(0)) { ($0 << 8) | T($1) }
    }

    private mutating func readString(_ n: Int) throws -> MPValue {
        let raw = try take(n)
        guard let s = String(bytes: raw, encoding: .utf8) else { throw MessagePackError.invalidUTF8 }
        return .string(s)
    }

    private mutating func readArray(_ n: Int) throws -> MPValue {
        var out: [MPValue] = []
        out.reserveCapacity(min(n, 1024))
        for _ in 0..<n { out.append(try read()) }
        return .array(out)
    }

    private mutating func readMap(_ n: Int) throws -> MPValue {
        var out: [(MPValue, MPValue)] = []
        for _ in 0..<n { out.append((try read(), try read())) }
        return .map(out)
    }
}
