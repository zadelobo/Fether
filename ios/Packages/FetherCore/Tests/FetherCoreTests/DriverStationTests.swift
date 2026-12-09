import XCTest
@testable import FetherCore

final class DriverStationTests: XCTestCase {
    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    /// Captured from the official Driver Station (2027.0.0-alpha-8), teleop, disabled.
    func testMatchesCapturedDriverStationPackets() {
        let captured: [(UInt16, UInt64, String)] = [
            (0x06c9, 0x7471_21f3, "06c9020240000000000000000000000200000000747121f30000000015b0e058"),
            (0x06ca, 0x7471_7026, "06ca020240000000000000000000000200000000747170260000000004081e95"),
            (0x07e1, 0x74c6_a4ec, "07e1020240000000000000000000000200000000" + "74c6a4ec000000008073290c"),
        ]
        for (seq, ts, want) in captured {
            let p = DriverStationPacket.encode(sequence: seq, enabled: false, mode: .teleop, timestampMicros: ts)
            XCTAssertEqual(hex(p), want)
        }
    }

    func testEnabledAndModeBits() {
        let en = DriverStationPacket.encode(sequence: 1, enabled: true, mode: .teleop, timestampMicros: 0)
        XCTAssertEqual(en[3], 0x06)
        XCTAssertEqual(en[4], 0x40)
        let auto = DriverStationPacket.encode(sequence: 1, enabled: false, mode: .auto, timestampMicros: 0)
        XCTAssertEqual(auto[3], 0x02)
        XCTAssertEqual(auto[4], 0x20)
    }

    func testNeverSetsRestartOrRebootRequests() {
        for mode in DriveMode.allCases {
            for enabled in [false, true] {
                let p = DriverStationPacket.encode(sequence: 9, enabled: enabled, mode: mode, timestampMicros: 123)
                XCTAssertEqual(p[4] & 0x1f, 0, "request bits must stay clear")
                XCTAssertEqual(p[3] & 0x81, 0, "no mode override or e-stop bits")
                XCTAssertEqual(p.count, DriverStationPacket.length)
            }
        }
    }

    func testCrc32cCheckValue() {
        XCTAssertEqual(DriverStationPacket.crc32c(Array("123456789".utf8)), 0xE306_9283)
    }
}
