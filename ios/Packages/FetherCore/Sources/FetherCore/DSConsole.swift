import Foundation

// TCP 1740 between the Driver Station and a Systemcore. Every message is
// `[u16 length BE][tag][payload]`, length counting tag + payload; a zero-length frame is a
// keepalive (each side sends one every 2 s).
//
// DS -> robot:  0xfe hello (no payload, first on connect: turns on alerts and version info),
//               0x12 joystick descriptors, 0x1b 0x02 every 10 s (meaning inferred: liveness).
// Robot -> DS:  0x0c print, 0x0b warning/error, 0x17 alert text, 0x18 alert state,
//               0x19 alert name, 0x1a terminal control text, 0x1c version info (display only,
//               see `DSConsoleMessage.version`), 0x13, 0x15.

/// One joystick as robot code sees it before any data arrives: `isGamepad`, the WPILib
/// `GenericHID.HIDType` number, a `SupportedOutputs` bitmask and a name.
public struct DSJoystickDescriptor: Equatable, Sendable {
    public var isGamepad: Bool
    public var gamepadType: UInt8
    public var supportedOutputs: UInt8
    public var name: String

    public init(isGamepad: Bool, gamepadType: UInt8, supportedOutputs: UInt8, name: String) {
        self.isGamepad = isGamepad; self.gamepadType = gamepadType
        self.supportedOutputs = supportedOutputs; self.name = name
    }

    func encode() -> [UInt8] {
        var n = Array(name.utf8)
        if n.count > 255 { n = Array(n.prefix(255)) }
        return [isGamepad ? 1 : 0, gamepadType, supportedOutputs, UInt8(n.count)] + n
    }
}

public enum DSConsoleFrame {
    public static let hello: UInt8 = 0xfe
    public static let descriptors: UInt8 = 0x12
    public static let liveness: UInt8 = 0x1b

    public static func frame(_ tag: UInt8, _ payload: [UInt8] = []) -> [UInt8] {
        let n = payload.count + 1
        return [UInt8(n >> 8), UInt8(n & 0xff), tag] + payload
    }

    public static let keepalive: [UInt8] = [0, 0]

    /// `[count]` then each descriptor, in slot order. A count of 0 clears them.
    public static func descriptors(_ d: [DSJoystickDescriptor]) -> [UInt8] {
        frame(descriptors, [UInt8(min(d.count, 6))] + d.prefix(6).flatMap { $0.encode() })
    }

    /// What the official Driver Station sends right after connecting.
    public static func connectSequence(_ d: [DSJoystickDescriptor]) -> [UInt8] {
        frame(hello) + descriptors(d) + frame(liveness, [0x02])
    }
}

/// Reassembles length-prefixed messages from a TCP byte stream.
public struct DSFrameReader: Sendable {
    private var buffer: [UInt8] = []

    public init() {}

    /// Appends bytes and returns every complete message (tag + payload). Keepalives are dropped.
    public mutating func append<C: Collection>(_ bytes: C) -> [[UInt8]] where C.Element == UInt8 {
        buffer.append(contentsOf: bytes)
        var out: [[UInt8]] = []
        var i = 0
        while buffer.count - i >= 2 {
            let n = Int(buffer[i]) << 8 | Int(buffer[i + 1])
            guard buffer.count - i - 2 >= n else { break }
            if n > 0 { out.append(Array(buffer[(i + 2)..<(i + 2 + n)])) }
            i += 2 + n
        }
        buffer.removeFirst(i)
        return out
    }
}

public enum DSConsoleMessage: Equatable, Sendable {
    /// Robot program output (`print`, `System.out`, `std::cout`), one line per message.
    case print(seq: UInt16, text: String)
    /// `DriverStation.reportWarning/reportError` and HAL errors.
    case report(seq: UInt16, isError: Bool, code: Int32, details: String, location: String, callStack: String)
    /// Alert text (WPILib's own "Joystick axis ... not available" and the like), keyed by alert id.
    case alert(id: UInt64, text: String)
    /// Version info (tag 0x1c), the robot's `MRC_Reporting_PublishVersion` records: bus 31 and
    /// device 0 for a version "without a bus or device identifier", e.g. "Robot Controller" /
    /// "limelightosr-2027.0.0-beta15". For display only: nothing in Fether acts on it.
    case version(bus: UInt8, device: UInt32, name: String, version: String)
    case other(tag: UInt8)

    public static func parse(_ m: [UInt8]) -> DSConsoleMessage? {
        guard let tag = m.first else { return nil }
        let b = m[...]
        switch tag {
        case 0x0c:
            // [f32 robot time][u16 seq][text]
            guard m.count >= 7, let seq: UInt16 = DSWire.readBE(b, 5) else { return nil }
            return .print(seq: seq, text: text(m[7...]))
        case 0x0b:
            // [f32 time][u16 seq][u16][i32 code][u8 flags][str16 details][str16 location][str16 call stack]
            guard m.count >= 14, let seq: UInt16 = DSWire.readBE(b, 5),
                  let code: UInt32 = DSWire.readBE(b, 9) else { return nil }
            var i = 14
            func str() -> String? {
                guard let n: UInt16 = DSWire.readBE(b, i), i + 2 + Int(n) <= m.count else { return nil }
                defer { i += 2 + Int(n) }
                return text(m[(i + 2)..<(i + 2 + Int(n))])
            }
            guard let details = str() else { return nil }
            let location = str() ?? "", stack = str() ?? ""
            return .report(seq: seq, isError: m[13] & 0x01 != 0, code: Int32(bitPattern: code),
                           details: details, location: location, callStack: stack)
        case 0x17:
            guard m.count >= 9, let id: UInt64 = DSWire.readBE(b, 1) else { return nil }
            return .alert(id: id, text: text(m[9...]))
        case 0x1c:
            // [u8 bus][u32 device BE][u8 name length][name][u8 version length][version].
            // Layout from the capture (bus 31, device 0) and mrclib's Reporting.h; the device
            // id's byte order is unproven (zero in the capture), so only device 0 is displayed.
            guard m.count >= 7, let device: UInt32 = DSWire.readBE(b, 2) else { return .other(tag: tag) }
            let nameLength = Int(m[6])
            guard m.count >= 7 + nameLength + 1 else { return .other(tag: tag) }
            let versionLength = Int(m[7 + nameLength])
            guard m.count == 8 + nameLength + versionLength else { return .other(tag: tag) }
            return .version(bus: m[1], device: device, name: text(m[7..<(7 + nameLength)]),
                            version: text(m[(8 + nameLength)...]))
        default:
            return .other(tag: tag)
        }
    }

    private static func text(_ s: ArraySlice<UInt8>) -> String {
        var t = String(decoding: s, as: UTF8.self)
        while t.hasSuffix("\n") || t.hasSuffix("\r") { t.removeLast() }
        return t
    }
}

/// Turns console messages into log lines once each: prints and reports are numbered by the robot
/// (separate counters that keep counting across reconnects and robot-code restarts), and alerts
/// are logged when their text changes.
public struct DSConsoleDeduper: Sendable {
    private var lastPrint: UInt16?
    private var lastReport: UInt16?
    private var alerts: [UInt64: String] = [:]

    public init() {}

    public mutating func accept(_ m: DSConsoleMessage) -> (LogLevel, String)? {
        switch m {
        case let .print(seq, text):
            guard Self.isNew(seq, &lastPrint) else { return nil }
            return (.info, text)
        case let .report(seq, isError, _, details, location, _):
            guard Self.isNew(seq, &lastReport) else { return nil }
            return (isError ? .error : .warn, location.isEmpty ? details : "\(details) (\(location))")
        case let .alert(id, text):
            guard alerts[id] != text else { return nil }
            alerts[id] = text
            return text.isEmpty ? nil : (.warn, text)
        case .version, .other:
            return nil
        }
    }

    /// Serial-number comparison: newer if up to half the space ahead. A jump of more than 1000
    /// backwards means the counter restarted (the daemon restarted), so it counts as new.
    static func isNew(_ seq: UInt16, _ last: inout UInt16?) -> Bool {
        if let l = last {
            let d = Int16(bitPattern: seq &- l)
            guard d > 0 || d < -1000 else { return false }
        }
        last = seq
        return true
    }
}
