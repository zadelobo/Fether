import XCTest
@testable import FetherCore

/// TCP 1740 console stream, against frames captured from the official Driver Station.
final class DSConsoleTests: XCTestCase {
    lazy var fixtures: DSProtocolTests.Fixtures = {
        let url = Bundle.module.url(forResource: "ds_captures", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode(DSProtocolTests.Fixtures.self, from: Data(contentsOf: url))
    }()

    // MARK: TCP 1740

    func testParsesCapturedConsoleFrames() {
        var reader = DSFrameReader()
        var robotMessages: [DSConsoleMessage] = []
        var descriptorFrame: [UInt8]?
        for f in fixtures.consoleFrames {
            let b = DSProtocolTests.bytes(f.hex)
            if f.direction == "dsToRobot" { descriptorFrame = b; continue }
            // Feed one byte at a time to exercise reassembly.
            for byte in b { robotMessages += reader.append([byte]).compactMap(DSConsoleMessage.parse) }
        }
        XCTAssertTrue(robotMessages.contains(.print(seq: 0x05a8, text: "PROBE line 265")))
        XCTAssertTrue(robotMessages.contains { if case .print(_, "PROBE unicode ✓ ü 日本 🚀") = $0 { return true }; return false })
        XCTAssertTrue(robotMessages.contains(.report(seq: 0x00f6, isError: false, code: 1, details: "PROBE warning 265",
                                                     location: "<frozen runpy>:198", callStack: "")))
        XCTAssertTrue(robotMessages.contains(.alert(id: 0x4c, text: "Joystick axis 6 on port 0 not available")))
        // The official DS's descriptor frame for a DualSense, rebuilt from its fields.
        let ds = DSJoystickDescriptor(isGamepad: true, gamepadType: 6, supportedOutputs: 0x0e, name: "DualSense Wireless Controller")
        XCTAssertEqual(DSConsoleFrame.descriptors([ds]), descriptorFrame)
    }

    func testFrameReaderKeepalivesAndSplits() {
        var r = DSFrameReader()
        XCTAssertEqual(r.append([0, 0, 0, 2, 0x1b]), [])
        XCTAssertEqual(r.append([0x02, 0, 0]), [[0x1b, 0x02]])
        XCTAssertEqual(DSConsoleFrame.connectSequence([FetherGamepad.descriptor]).prefix(3), [0, 1, 0xfe])
        XCTAssertEqual(DSConsoleFrame.descriptors([]), [0, 2, 0x12, 0])
    }

    func testConsoleDedupe() {
        var d = DSConsoleDeduper()
        XCTAssertNotNil(d.accept(.print(seq: 10, text: "a")))
        XCTAssertNil(d.accept(.print(seq: 10, text: "a")), "replayed line")
        XCTAssertNil(d.accept(.print(seq: 9, text: "old")))
        XCTAssertNotNil(d.accept(.print(seq: 11, text: "b")))
        XCTAssertNotNil(d.accept(.report(seq: 3, isError: true, code: 1, details: "x", location: "", callStack: "")),
                        "reports have their own counter")
        var w = DSConsoleDeduper()
        _ = w.accept(.print(seq: 0xfffe, text: "a"))
        XCTAssertNotNil(w.accept(.print(seq: 1, text: "wrapped")))
        XCTAssertNotNil(w.accept(.print(seq: 2, text: "c")))
        var r = DSConsoleDeduper()
        _ = r.accept(.print(seq: 5000, text: "a"))
        XCTAssertNotNil(r.accept(.print(seq: 1, text: "daemon restarted")))
        XCTAssertEqual(d.accept(.alert(id: 1, text: "Joystick gone"))?.0, .warn)
        XCTAssertNil(d.accept(.alert(id: 1, text: "Joystick gone")))
        XCTAssertEqual(d.accept(.report(seq: 4, isError: true, code: 1, details: "bad", location: "robot.py:3", callStack: ""))?.1,
                       "bad (robot.py:3)")
    }

    /// Tag 0x1c, from the capture: `[bus 31][device 0][len]"Robot Controller"[len]"limelightosr-..."`.
    func testParsesCapturedVersionInfo() throws {
        var versions: [DSConsoleMessage] = []
        var reader = DSFrameReader()
        for f in fixtures.consoleFrames where f.direction == "robotToDS" {
            versions += reader.append(DSProtocolTests.bytes(f.hex)).compactMap(DSConsoleMessage.parse).filter {
                if case .version = $0 { return true }; return false
            }
        }
        XCTAssertEqual(versions, [.version(bus: 31, device: 0, name: "Robot Controller", version: "limelightosr-2027.0.0-beta15")])
        // Display only: it never becomes a log line.
        var d = DSConsoleDeduper()
        XCTAssertNil(try d.accept(XCTUnwrap(versions.first)))
    }

    func testMalformedVersionInfoIsIgnored() {
        let good: [UInt8] = [0x1c, 31, 0, 0, 0, 0, 1, 0x41, 2, 0x31, 0x32]
        XCTAssertEqual(DSConsoleMessage.parse(good), .version(bus: 31, device: 0, name: "A", version: "12"))
        XCTAssertEqual(DSConsoleMessage.parse(Array(good.dropLast())), .other(tag: 0x1c), "version cut short")
        XCTAssertEqual(DSConsoleMessage.parse(good + [0]), .other(tag: 0x1c), "trailing bytes")
        XCTAssertEqual(DSConsoleMessage.parse([0x1c, 31, 0, 0]), .other(tag: 0x1c))
        XCTAssertEqual(DSConsoleMessage.parse([0x1c]), .other(tag: 0x1c))
        XCTAssertEqual(DSConsoleMessage.parse([0x1c, 31, 0, 0, 0, 0, 200, 0x41]), .other(tag: 0x1c), "name runs past the end")
    }
}
