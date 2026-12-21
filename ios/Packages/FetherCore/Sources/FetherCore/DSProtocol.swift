import Foundation

// The official 2027 FIRST Driver Station protocol as a Systemcore's MrcCommDaemon speaks it,
// decoded from captures of Driver Station 2027.0.0-alpha-8 and checked against what WPILib on
// the robot reports and against the daemon's own decode log. The README's "Driver Station
// protocol" section is the spec; fields marked inferred there are marked here too.
//
// UDP 1110, DS -> robot, every 20 ms (`DSControlPacket`):
//     0-1   sequence number, big endian
//     2     0x02
//     3     control: bits 0-1 mode (1 auto, 2 teleop, 3 utility), 0x04 Enabled, 0x08 FMS attached,
//           0x10 timed match, 0x80 E-STOP (latches in the daemon until it restarts)
//     4     0x40 as the Driver Station sends it; 0x04 restarts robot code, 0x08 reboots the
//           Systemcore. Fether never sets either
//     5-14  zero
//     15    0x02
//     16-23 sender timestamp, microseconds, big endian
//     24-27 CRC-32C of the tagged body (bytes 32...), little endian
//     28-31 CRC-32C of bytes 0-27, little endian
//     32... tags: [length][id][payload], length counts id + payload
//
// UDP 1110, robot -> DS, one reply per packet (`DSStatus`):
//     0-1   sequence echo; 2 0x02; 3 the daemon's effective control byte (as above);
//     4     status: 0x20 robot code running (0x00 with no program), 0x40 and 0x01 inferred;
//     15    control byte as robot code last acknowledged it (0x00 with no program);
//     16-19 CRC-32C of the body (24...), 20-23 CRC-32C of bytes 0-19, both little endian;
//     24... tags, same framing.

public enum DSWire {
    public static let udpPort: UInt16 = 1110
    public static let tcpPort: UInt16 = 1740

    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0x82F6_3B78 : c >> 1 }
        return c
    }

    /// CRC-32C (Castagnoli).
    public static func crc32c<C: Collection>(_ bytes: C) -> UInt32 where C.Element == UInt8 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    static func appendBE<T: FixedWidthInteger>(_ v: T, to out: inout [UInt8]) {
        for i in stride(from: T.bitWidth / 8 - 1, through: 0, by: -1) { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) }
    }

    static func appendLE(_ v: UInt32, to out: inout [UInt8]) {
        for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: v >> (8 * UInt32(i)))) }
    }

    static func readBE<T: FixedWidthInteger>(_ b: ArraySlice<UInt8>, _ at: Int) -> T? {
        let n = T.bitWidth / 8
        guard at >= b.startIndex, at + n <= b.endIndex else { return nil }
        var v: T = 0
        for i in 0..<n { v = (v << 8) | T(b[at + i]) }
        return v
    }

    static func readLE32(_ b: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[at + $1]) << (8 * UInt32($1)) }
    }

    /// Splits a tagged body into `(id, payload)` pairs. Nil if a length runs past the end.
    static func tags(_ body: ArraySlice<UInt8>) -> [(id: UInt8, payload: ArraySlice<UInt8>)]? {
        var out: [(UInt8, ArraySlice<UInt8>)] = []
        var i = body.startIndex
        while i < body.endIndex {
            let n = Int(body[i])
            guard n >= 1, i + 1 + n <= body.endIndex else { return nil }
            out.append((body[i + 1], body[(i + 2)..<(i + 1 + n)]))
            i += 1 + n
        }
        return out
    }
}

/// The control byte (packet byte 3). Only the mode and Enabled can be expressed: FMS attached,
/// timed match and e-stop are deliberately absent, so Fether can never send them.
public struct DSControlWord: Equatable, Sendable {
    public var mode: DriveMode
    public var enabled: Bool

    public init(mode: DriveMode, enabled: Bool) { self.mode = mode; self.enabled = enabled }

    public static let enabledBit: UInt8 = 0x04

    public var byte: UInt8 {
        let m: UInt8 = mode == .auto ? 1 : 2
        return m | (enabled ? Self.enabledBit : 0)
    }
}

/// One joystick slot's data (tag 0x2c). Axes are -1...1 (triggers 0...1), sent as int16 x 32767;
/// every button listed is reported available to WPILib, pressed or not.
public struct DSJoystickState: Equatable, Sendable {
    public static let tag: UInt8 = 0x2c
    public static let maxAxes = 8
    public static let maxButtons = 64

    public var axes: [Double]
    public var buttons: [Bool]

    public init(axes: [Double], buttons: [Bool]) {
        self.axes = Array(axes.prefix(Self.maxAxes))
        self.buttons = Array(buttons.prefix(Self.maxButtons))
    }

    public static func axisValue(_ v: Double) -> Int16 {
        guard v.isFinite else { return 0 }
        return Int16((min(1, max(-1, v)) * 32767).rounded())
    }

    /// `[length][0x2c][axis mask][int16 BE per axis][0x00 no touchpads][button nibbles]`.
    /// Buttons go four to a byte, most significant first: high nibble "available", low nibble
    /// "pressed", so byte k from the end covers buttons 4k...4k+3.
    public func encodeTag() -> [UInt8] {
        var p: [UInt8] = [Self.tag]
        p.append(axes.isEmpty ? 0 : UInt8((1 << axes.count) - 1))
        for a in axes { DSWire.appendBE(UInt16(bitPattern: Self.axisValue(a)), to: &p) }
        p.append(0) // touchpad records
        let nibbles = (buttons.count + 3) / 4
        for k in stride(from: nibbles - 1, through: 0, by: -1) {
            var avail: UInt8 = 0, pressed: UInt8 = 0
            for bit in 0..<4 where 4 * k + bit < buttons.count {
                avail |= 1 << bit
                if buttons[4 * k + bit] { pressed |= 1 << bit }
            }
            p.append(avail << 4 | pressed)
        }
        return [UInt8(p.count)] + p
    }
}

public enum DSControlPacket {
    public static let headerLength = 32
    static let version: UInt8 = 0x02
    static let byte4: UInt8 = 0x40
    static let byte15: UInt8 = 0x02
    /// Byte 4 request bits that restart robot code (0x04) or reboot the Systemcore (0x08).
    public static let forbiddenByte4: UInt8 = 0x0C
    /// Byte 3 bits Fether never sends: FMS attached, timed match, e-stop.
    public static let forbiddenByte3: UInt8 = 0x98
    /// Time tag; the robot echoes its value back in status tag 0x33.
    public static let timeTag: UInt8 = 0x32

    public static func encode(sequence: UInt16, control: DSControlWord, timestampMicros: UInt64,
                              joysticks: [DSJoystickState], timeTagMicros: UInt64? = nil) -> [UInt8] {
        var body: [UInt8] = []
        for j in joysticks.prefix(6) { body += j.encodeTag() }
        if let t = timeTagMicros {
            body += [9, timeTag]
            DSWire.appendBE(t, to: &body)
        }
        var p = [UInt8](repeating: 0, count: 28)
        p[0] = UInt8(sequence >> 8); p[1] = UInt8(sequence & 0xff)
        p[2] = version
        p[3] = control.byte & ~forbiddenByte3
        p[4] = byte4 & ~forbiddenByte4
        p[15] = byte15
        for i in 0..<8 { p[16 + i] = UInt8(truncatingIfNeeded: timestampMicros >> (56 - 8 * UInt64(i))) }
        let bodyCRC = DSWire.crc32c(body)
        for i in 0..<4 { p[24 + i] = UInt8(truncatingIfNeeded: bodyCRC >> (8 * UInt32(i))) }
        DSWire.appendLE(DSWire.crc32c(p), to: &p)
        return p + body
    }
}

/// What one datagram on the status port turned out to be.
public enum DSStatusParse: Equatable, Sendable {
    /// A reply Fether understands: version `0x02` and both CRCs valid.
    case accepted(DSStatus)
    /// Well formed as far as can be told, but not this protocol generation (version byte other
    /// than `0x02`, or valid CRCs around a tag body that does not frame). Never acted on.
    case unsupported(versionByte: UInt8)
    /// Damaged or not a status packet at all: too short, or a bad CRC under version `0x02`.
    case corrupt

    public var accepted: DSStatus? {
        if case let .accepted(s) = self { return s }
        return nil
    }
}

/// A robot reply (UDP 1110, robot -> DS).
public struct DSStatus: Equatable, Sendable {
    public var sequence: UInt16
    /// The daemon's effective control byte (mode, Enabled, e-stop).
    public var control: UInt8
    public var status: UInt8
    /// The control byte as robot code last acknowledged it.
    public var programControl: UInt8
    /// Tag 0x33: the DS time tag being echoed, and the robot's estimate of DS time when it replied.
    public var timeEcho: (echoed: UInt64, robotDSTime: UInt64)?
    /// Tag 0x35, first 16 bits, read as millivolts. Inferred: this Pi image has no battery sense.
    public var batteryVolts: Double?

    public static func == (a: DSStatus, b: DSStatus) -> Bool {
        a.sequence == b.sequence && a.control == b.control && a.status == b.status
            && a.programControl == b.programControl && a.batteryVolts == b.batteryVolts
            && a.timeEcho?.echoed == b.timeEcho?.echoed && a.timeEcho?.robotDSTime == b.timeEcho?.robotDSTime
    }

    public var enabled: Bool { control & DSControlWord.enabledBit != 0 }
    public var eStopped: Bool { control & 0x80 != 0 }
    public var codeRunning: Bool { status & 0x20 != 0 }
    public var mode: DriveMode? {
        switch control & 0x03 {
        case 1: return .auto
        case 2: return .teleop
        default: return nil
        }
    }

    /// What the robot is honoring, for display.
    public var robotState: RobotState {
        guard enabled, !eStopped, let mode else { return .disabled }
        return mode == .auto ? .auto : .teleop
    }

    /// Parses and checks both CRCs. Nil for anything that is not an accepted reply; use
    /// `classify` to tell an unsupported protocol from a corrupt packet.
    public static func parse(_ b: [UInt8]) -> DSStatus? { classify(b).accepted }

    /// Sorts one datagram into accepted, unsupported (well-formed but not this protocol
    /// generation) or corrupt. Silence (no datagram at all) is the caller's to notice.
    ///
    /// - Version byte (2) other than `0x02`: unsupported. A later generation may also move the
    ///   CRC fields, so nothing else about such a packet can be trusted.
    /// - Version `0x02` with a bad CRC or a packet too short: corrupt (damage, or not a robot).
    /// - Version `0x02` and both CRCs valid, but a tag body that does not frame: unsupported.
    public static func classify(_ b: [UInt8]) -> DSStatusParse {
        guard b.count >= 3 else { return .corrupt }
        guard b[2] == 0x02 else { return .unsupported(versionByte: b[2]) }
        guard b.count >= 24,
              DSWire.readLE32(b, 20) == DSWire.crc32c(b[0..<20]),
              DSWire.readLE32(b, 16) == DSWire.crc32c(b[24...]) else { return .corrupt }
        guard let tags = DSWire.tags(b[24...]) else { return .unsupported(versionByte: b[2]) }
        var s = DSStatus(sequence: UInt16(b[0]) << 8 | UInt16(b[1]), control: b[3], status: b[4],
                         programControl: b[15])
        for (id, p) in tags {
            switch id {
            case 0x33 where p.count >= 16:
                if let e: UInt64 = DSWire.readBE(p, p.startIndex), let r: UInt64 = DSWire.readBE(p, p.startIndex + 8) {
                    s.timeEcho = (e, r)
                }
            case 0x35 where p.count >= 2:
                if let mv: UInt16 = DSWire.readBE(p, p.startIndex) { s.batteryVolts = Double(mv) / 1000 }
            default: break
            }
        }
        return .accepted(s)
    }

    init(sequence: UInt16, control: UInt8, status: UInt8, programControl: UInt8) {
        self.sequence = sequence; self.control = control; self.status = status; self.programControl = programControl
    }
}

/// How the phone appears to robot code: one Xbox controller in slot 0, laid out like WPILib
/// 2027's `XboxController` (and what the official Driver Station sends for a gamepad):
/// axes left X, left Y, right X, right Y, left trigger, right trigger; buttons A, B, X, Y,
/// View, Xbox, Menu, left stick, right stick, LB, RB, D-pad up, down, left, right (0-based).
public enum FetherGamepad {
    public static let descriptor = DSJoystickDescriptor(isGamepad: true, gamepadType: 3 /* XBOX_ONE */,
                                                         supportedOutputs: 0, name: "Fether")
    public static let buttonCount = 15

    /// `InputSnapshot.buttons` index (A, B, X, Y, L1, R1, Back, Start, L3, R3) -> WPILib button.
    static let buttonMap: [Int] = [0, 1, 2, 3, 9, 10, 4, 6, 7, 8]

    public static func joystick(_ s: InputSnapshot) -> DSJoystickState {
        var buttons = [Bool](repeating: false, count: buttonCount)
        for (i, b) in buttonMap.enumerated() where i < s.buttons.count && s.buttons[i] { buttons[b] = true }
        if s.pov >= 0 {
            let up = [315, 0, 45].contains(s.pov), down = [135, 180, 225].contains(s.pov)
            let left = [225, 270, 315].contains(s.pov), right = [45, 90, 135].contains(s.pov)
            buttons[11] = up; buttons[12] = down; buttons[13] = left; buttons[14] = right
        }
        let a = s.axes + [0, 0, 0, 0]
        return DSJoystickState(axes: [a[0], a[1], a[2], a[3], s.triggers[0], s.triggers[1]], buttons: buttons)
    }
}
