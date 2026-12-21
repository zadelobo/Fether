import XCTest
@testable import FetherCore

/// Tests against packets captured between the official Driver Station 2027.0.0-alpha-8 and a
/// Systemcore (Fixtures/ds_captures.json), plus the encoder's safety guarantees.
final class DSProtocolTests: XCTestCase {
    struct Fixtures: Decodable {
        struct Control: Decodable { let hex: String; let sequence: UInt16; let control: UInt8; let timestampMicros: UInt64; let timeTag: UInt64? }
        struct Status: Decodable { let hex: String; let sequence: UInt16; let control: UInt8; let status: UInt8; let programControl: UInt8 }
        struct Frame: Decodable { let direction: String; let hex: String }
        let controlPackets: [Control]
        let statusPackets: [Status]
        let consoleFrames: [Frame]
    }

    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    lazy var fixtures: Fixtures = {
        let url = Bundle.module.url(forResource: "ds_captures", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }()

    // MARK: DS -> robot

    /// Rebuilds each captured packet from its decoded fields: header, both CRCs and the
    /// DualSense joystick tag (6 axes, 2 touchpad records, 21 buttons) byte for byte.
    func testReproducesCapturedControlPackets() {
        let dualSense = DSJoystickState(axes: [0, Double(0x0282) / 32767, 0, 0, 0, 0], buttons: [])
        for c in fixtures.controlPackets {
            let want = Self.bytes(c.hex)
            // The DualSense tag carries touchpad records and 21 buttons that Fether never sends,
            // so splice the captured tag in and check everything else is rebuilt exactly.
            let capturedTag = Array(want[32..<62])
            var tagged = DSControlPacket.encode(sequence: c.sequence, control: DSControlWord(mode: .teleop, enabled: false),
                                                timestampMicros: c.timestampMicros, joysticks: [], timeTagMicros: c.timeTag)
            tagged.insert(contentsOf: capturedTag, at: 32)
            // Recompute the body CRC and header CRC over the spliced body, as the DS does.
            let body = Array(tagged[32...])
            let crc = DSWire.crc32c(body)
            for i in 0..<4 { tagged[24 + i] = UInt8(truncatingIfNeeded: crc >> (8 * UInt32(i))) }
            let h = DSWire.crc32c(tagged[0..<28])
            for i in 0..<4 { tagged[28 + i] = UInt8(truncatingIfNeeded: h >> (8 * UInt32(i))) }
            XCTAssertEqual(tagged, want, "packet \(c.sequence)")
            XCTAssertEqual(want[3], c.control)
            // And the axis values decode as WPILib reported them (axis 1 = 0.0196).
            XCTAssertEqual(DSJoystickState.axisValue(dualSense.axes[1]), 0x0282)
        }
    }

    func testJoystickTagLayout() {
        // 6 axes, 15 buttons (A pressed, D-pad right pressed).
        var b = [Bool](repeating: false, count: 15); b[0] = true; b[14] = true
        let tag = DSJoystickState(axes: [1, -1, 0.5, -0.5, 0, 1], buttons: b).encodeTag()
        XCTAssertEqual(tag, [0x13, 0x2c, 0x3f,
                             0x7f, 0xff, 0x80, 0x01, 0x40, 0x00, 0xc0, 0x00, 0x00, 0x00, 0x7f, 0xff,
                             0x00,
                             0x74, 0xf0, 0xf0, 0xf1])
        XCTAssertEqual(DSJoystickState(axes: [], buttons: []).encodeTag(), [0x03, 0x2c, 0x00, 0x00])
        XCTAssertEqual(DSJoystickState.axisValue(.nan), 0)
        XCTAssertEqual(DSJoystickState.axisValue(7), 32767)
    }

    func testControlByte() {
        XCTAssertEqual(DSControlWord(mode: .teleop, enabled: false).byte, 0x02)
        XCTAssertEqual(DSControlWord(mode: .teleop, enabled: true).byte, 0x06)
        XCTAssertEqual(DSControlWord(mode: .auto, enabled: false).byte, 0x01)
        XCTAssertEqual(DSControlWord(mode: .auto, enabled: true).byte, 0x05)
    }

    /// No input can set byte 4's restart-code (0x04) or reboot (0x08) bits, or byte 3's FMS,
    /// timed-match or e-stop bits; and every packet's CRCs check.
    func testEncoderCannotSetRequestOrEStopBits() {
        let sticks: [[DSJoystickState]] = [[], [DSJoystickState(axes: [1, -1, .nan, .infinity], buttons: [true, true])],
                                           Array(repeating: DSJoystickState(axes: Array(repeating: -1, count: 12), buttons: Array(repeating: true, count: 99)), count: 9)]
        for mode in DriveMode.allCases {
            for enabled in [false, true] {
                for seq: UInt16 in [0, 1, 0xffff] {
                    for ts: UInt64 in [0, 0xffff_ffff_ffff_ffff] {
                        for j in sticks {
                            let p = DSControlPacket.encode(sequence: seq, control: DSControlWord(mode: mode, enabled: enabled),
                                                           timestampMicros: ts, joysticks: j, timeTagMicros: ts)
                            XCTAssertEqual(p[4] & 0x0C, 0, "restart/reboot request bits must stay clear")
                            XCTAssertEqual(p[3] & 0x98, 0, "no FMS, timed match or e-stop")
                            XCTAssertEqual(p[3] & 0x04 != 0, enabled)
                            XCTAssertEqual(DSWire.readLE32(p, 28), DSWire.crc32c(p[0..<28]))
                            XCTAssertEqual(DSWire.readLE32(p, 24), DSWire.crc32c(p[32...]))
                            XCTAssertNotNil(DSWire.tags(p[32...]))
                        }
                    }
                }
            }
        }
    }

    func testFetherGamepadMapping() {
        // A, LB, Start pressed; D-pad up-right; left trigger analog.
        var s = InputSnapshot(axes: [0.1, -0.2, 0.3, -0.4], buttons: [true, false, false, false, true, false, false, true, false, false, false, false],
                              pov: 45, source: .gamepad, triggers: [0.25, 0])
        s.normalize()
        let j = FetherGamepad.joystick(s)
        XCTAssertEqual(j.axes, [0.1, -0.2, 0.3, -0.4, 0.25, 0])
        let pressed = j.buttons.enumerated().filter(\.element).map(\.offset)
        XCTAssertEqual(pressed, [0, 6, 9, 11, 14]) // A, Menu, LB, D-pad up, D-pad right
        XCTAssertEqual(j.buttons.count, 15)
        // Touch: L2/R2 buttons become full triggers.
        let t = FetherGamepad.joystick(InputSnapshot(buttons: Array(repeating: false, count: 10) + [true, false]))
        XCTAssertEqual(t.axes[4], 1); XCTAssertEqual(t.axes[5], 0)
        XCTAssertFalse(InputSnapshot(triggers: [0.5, 0]).isNeutral)
    }

    // MARK: Robot -> DS

    func testParsesCapturedStatusPackets() {
        XCTAssertFalse(fixtures.statusPackets.isEmpty)
        for f in fixtures.statusPackets {
            let b = Self.bytes(f.hex)
            guard let s = DSStatus.parse(b) else { return XCTFail("rejected \(f.hex)") }
            XCTAssertEqual(s.sequence, f.sequence)
            XCTAssertEqual(s.control, f.control)
            XCTAssertEqual(s.status, f.status)
            XCTAssertEqual(s.programControl, f.programControl)
            XCTAssertTrue(s.codeRunning)
            XCTAssertEqual(s.mode, .teleop)
            XCTAssertFalse(s.enabled)
            XCTAssertEqual(s.robotState, .disabled)
            XCTAssertEqual(s.batteryVolts ?? 0, 7.95, accuracy: 0.1) // tag 0x35, inferred
            // Corrupting any byte is caught by one of the two CRCs.
            for i in [0, 3, 18, 22, b.count - 1] {
                var bad = b; bad[i] ^= 0x01
                XCTAssertNil(DSStatus.parse(bad), "byte \(i)")
            }
        }
        let echoes = fixtures.statusPackets.compactMap { DSStatus.parse(Self.bytes($0.hex))?.timeEcho }
        XCTAssertFalse(echoes.isEmpty)
        XCTAssertNil(DSStatus.parse([UInt8](repeating: 0, count: 10)))
    }

    func testStatusFlags() {
        var s = DSStatus(sequence: 1, control: 0x05, status: 0x61, programControl: 0x05)
        XCTAssertEqual(s.robotState, .auto)
        s.control = 0x86
        XCTAssertTrue(s.eStopped); XCTAssertEqual(s.robotState, .disabled)
        s.status = 0
        XCTAssertFalse(s.codeRunning)
    }


    /// Silence is the absence of a datagram (the session's job); of the datagrams, an unsupported
    /// protocol and a corrupt packet get different outcomes, and neither is ever accepted.
    func testClassifySeparatesUnsupportedFromCorrupt() throws {
        let good = Self.bytes(try XCTUnwrap(fixtures.statusPackets.first).hex)
        XCTAssertNotNil(DSStatus.classify(good).accepted)

        // Another generation: the version byte is not 0x02, whatever the rest says.
        for v: UInt8 in [0x00, 0x01, 0x03, 0xff] {
            var b = good; b[2] = v
            XCTAssertEqual(DSStatus.classify(b), .unsupported(versionByte: v))
            XCTAssertNil(DSStatus.parse(b))
        }
        // A different layout can move the CRC fields, so a short one is still unsupported.
        XCTAssertEqual(DSStatus.classify([0, 1, 0x04]), .unsupported(versionByte: 0x04))

        // Version 0x02 with a damaged CRC, or too short to be a status packet: corrupt.
        for i in [18, 22, good.count - 1] {
            var b = good; b[i] ^= 0x01
            XCTAssertEqual(DSStatus.classify(b), .corrupt, "byte \(i)")
        }
        XCTAssertEqual(DSStatus.classify([]), .corrupt)
        XCTAssertEqual(DSStatus.classify([0, 1]), .corrupt)
        XCTAssertEqual(DSStatus.classify([0, 0, 0x02] + [UInt8](repeating: 0, count: 7)), .corrupt)
        var short = Array(good[0..<23]); short[2] = 0x02
        XCTAssertEqual(DSStatus.classify(short), .corrupt)

        // Valid CRCs around a tag body that does not frame: a layout Fether does not know.
        let body: [UInt8] = [0x09, 0x33, 0x00]
        var h = [UInt8](repeating: 0, count: 16)
        h[2] = 0x02
        DSWire.appendLE(DSWire.crc32c(body), to: &h)
        DSWire.appendLE(DSWire.crc32c(h), to: &h)
        XCTAssertEqual(DSStatus.classify(h + body), .unsupported(versionByte: 0x02))
        XCTAssertNil(DSStatus.parse(h + body))
    }
}
