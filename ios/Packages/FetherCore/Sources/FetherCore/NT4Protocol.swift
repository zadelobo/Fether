import Foundation

/// NT4 data types used by Fether, with their wire type codes and type strings
/// (NT4 spec, "Supported Data Types").
public enum NT4Value: Equatable, Sendable {
    case boolean(Bool)
    case double(Double)
    case int(Int64)
    case float(Float)
    case string(String)
    case booleanArray([Bool])
    case doubleArray([Double])
    case intArray([Int64])
    case floatArray([Float])
    case stringArray([String])

    public var typeCode: UInt8 {
        switch self {
        case .boolean: return 0
        case .double: return 1
        case .int: return 2
        case .float: return 3
        case .string: return 4
        case .booleanArray: return 16
        case .doubleArray: return 17
        case .intArray: return 18
        case .floatArray: return 19
        case .stringArray: return 20
        }
    }

    public var typeString: String {
        switch self {
        case .boolean: return "boolean"
        case .double: return "double"
        case .int: return "int"
        case .float: return "float"
        case .string: return "string"
        case .booleanArray: return "boolean[]"
        case .doubleArray: return "double[]"
        case .intArray: return "int[]"
        case .floatArray: return "float[]"
        case .stringArray: return "string[]"
        }
    }

    /// Builds a value from a decoded binary message; nil if the type code or payload is not supported.
    public init?(typeCode: UInt8, payload: MPValue) {
        func array<T>(_ f: (MPValue) -> T?) -> [T]? {
            guard case let .array(items) = payload else { return nil }
            let mapped = items.compactMap(f)
            return mapped.count == items.count ? mapped : nil
        }
        func bool(_ v: MPValue) -> Bool? { if case let .bool(b) = v { return b }; return nil }
        func string(_ v: MPValue) -> String? { if case let .string(s) = v { return s }; return nil }
        switch typeCode {
        case 0: guard let v = bool(payload) else { return nil }; self = .boolean(v)
        case 1: guard let v = payload.doubleValue else { return nil }; self = .double(v)
        case 2: guard let v = payload.int64 else { return nil }; self = .int(v)
        case 3: guard let v = payload.doubleValue else { return nil }; self = .float(Float(v))
        case 4: guard let v = string(payload) else { return nil }; self = .string(v)
        case 16: guard let v = array(bool) else { return nil }; self = .booleanArray(v)
        case 17: guard let v = array({ $0.doubleValue }) else { return nil }; self = .doubleArray(v)
        case 18: guard let v = array({ $0.int64 }) else { return nil }; self = .intArray(v)
        case 19: guard let v = array({ $0.doubleValue.map(Float.init) }) else { return nil }; self = .floatArray(v)
        case 20: guard let v = array(string) else { return nil }; self = .stringArray(v)
        default: return nil
        }
    }

    func encode(into w: inout MessagePackWriter) {
        switch self {
        case let .boolean(v): w.write(v)
        case let .double(v): w.write(v)
        case let .int(v): w.write(v)
        case let .float(v): w.write(v)
        case let .string(v): w.write(v)
        case let .booleanArray(a): w.writeArrayHeader(a.count); a.forEach { w.write($0) }
        case let .doubleArray(a): w.writeArrayHeader(a.count); a.forEach { w.write($0) }
        case let .intArray(a): w.writeArrayHeader(a.count); a.forEach { w.write($0) }
        case let .floatArray(a): w.writeArrayHeader(a.count); a.forEach { w.write($0) }
        case let .stringArray(a): w.writeArrayHeader(a.count); a.forEach { w.write($0) }
        }
    }
}

/// One NT4 binary message: `[id, timestamp, type, value]`.
public struct NT4BinaryMessage: Equatable, Sendable {
    public var id: Int64
    public var timestampMicros: Int64
    public var typeCode: UInt8
    public var value: MPValue

    public init(id: Int64, timestampMicros: Int64, typeCode: UInt8, value: MPValue) {
        self.id = id
        self.timestampMicros = timestampMicros
        self.typeCode = typeCode
        self.value = value
    }
}

public enum NT4Wire {
    public static let subprotocolV41 = "v4.1.networktables.first.wpi.edu"
    public static let subprotocolV40 = "networktables.first.wpi.edu"
    public static let port = 5810
    /// Topic ID reserved for RTT / time sync messages.
    public static let rttID: Int64 = -1

    /// Encodes a value update. Several may be concatenated into one binary frame.
    public static func encodeValue(pubuid: Int64, timestampMicros: Int64, value: NT4Value,
                                   into w: inout MessagePackWriter) {
        w.writeArrayHeader(4)
        w.write(pubuid)
        w.write(timestampMicros)
        w.write(unsigned: UInt64(value.typeCode))
        value.encode(into: &w)
    }

    /// RTT request: ID -1, timestamp 0, int value carrying the client's local time.
    public static func encodeTimeSyncRequest(localMicros: Int64) -> [UInt8] {
        var w = MessagePackWriter()
        w.writeArrayHeader(4)
        w.write(rttID)
        w.write(Int64(0))
        w.write(unsigned: 2) // int
        w.write(localMicros)
        return w.bytes
    }

    /// Decodes every complete 4-element message in a binary frame. Messages that
    /// are not 4-element arrays with integer header fields are skipped, as the spec allows.
    public static func decodeBinaryFrame(_ bytes: [UInt8]) throws -> [NT4BinaryMessage] {
        var r = MessagePackReader(bytes)
        var out: [NT4BinaryMessage] = []
        while !r.isAtEnd {
            let v = try r.read()
            guard case let .array(items) = v, items.count == 4,
                  let id = items[0].int64,
                  let ts = items[1].int64,
                  let type = items[2].int64, (0...255).contains(type)
            else { continue }
            out.append(NT4BinaryMessage(id: id, timestampMicros: ts, typeCode: UInt8(type), value: items[3]))
        }
        return out
    }

    // MARK: JSON control messages

    public static func publish(name: String, pubuid: Int, type: String,
                               properties: [String: Any] = [:]) -> [String: Any] {
        ["method": "publish",
         "params": ["name": name, "pubuid": pubuid, "type": type, "properties": properties]]
    }

    public static func unpublish(pubuid: Int) -> [String: Any] {
        ["method": "unpublish", "params": ["pubuid": pubuid]]
    }

    public static func subscribe(topics: [String], subuid: Int, options: [String: Any] = [:]) -> [String: Any] {
        ["method": "subscribe", "params": ["topics": topics, "subuid": subuid, "options": options]]
    }

    /// A text frame is a JSON array of control messages.
    public static func textFrame(_ messages: [[String: Any]]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: messages, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public struct Announce: Equatable, Sendable {
        public var name: String
        public var id: Int64
        public var type: String
        public var pubuid: Int64?
    }

    public enum ServerControl: Equatable, Sendable {
        case announce(Announce)
        case unannounce(name: String, id: Int64)
        case properties(name: String)
    }

    /// Parses a server text frame, ignoring malformed or unknown messages per spec.
    public static func parseTextFrame(_ text: String) -> [ServerControl] {
        guard let data = text.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        var out: [ServerControl] = []
        for item in arr {
            guard let obj = item as? [String: Any],
                  let method = obj["method"] as? String,
                  let params = obj["params"] as? [String: Any] else { continue }
            switch method {
            case "announce":
                guard let name = params["name"] as? String,
                      let id = (params["id"] as? NSNumber)?.int64Value,
                      let type = params["type"] as? String else { continue }
                let pubuid = (params["pubuid"] as? NSNumber)?.int64Value
                out.append(.announce(Announce(name: name, id: id, type: type, pubuid: pubuid)))
            case "unannounce":
                guard let name = params["name"] as? String,
                      let id = (params["id"] as? NSNumber)?.int64Value else { continue }
                out.append(.unannounce(name: name, id: id))
            case "properties":
                guard let name = params["name"] as? String else { continue }
                out.append(.properties(name: name))
            default:
                continue
            }
        }
        return out
    }
}
