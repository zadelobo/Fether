import XCTest
@testable import FetherCore

final class LogicTests: XCTestCase {
    func testTimeSyncKeepsLowestRTTSample() {
        var ts = TimeSync()
        XCTAssertNil(ts.serverTime(localMicros: 0))
        // Sent at 1000, server says 50_000, received at 1400: RTT 400, offset 50_000 + 200 - 1400.
        ts.handleReply(echoedLocalMicros: 1000, serverMicros: 50_000, nowLocalMicros: 1400)
        XCTAssertEqual(ts.offsetMicros, 48_800)
        XCTAssertEqual(ts.serverTime(localMicros: 2000), 50_800)
        // Worse RTT does not move the offset but is reported.
        ts.handleReply(echoedLocalMicros: 2000, serverMicros: 99_999, nowLocalMicros: 3000)
        XCTAssertEqual(ts.offsetMicros, 48_800)
        XCTAssertEqual(ts.lastRTTMicros, 1000)
        // Better RTT replaces it.
        ts.handleReply(echoedLocalMicros: 4000, serverMicros: 53_000, nowLocalMicros: 4100)
        XCTAssertEqual(ts.offsetMicros, 53_000 + 50 - 4100)
    }

    func testBackoffDoublesToCap() {
        var b = Backoff(initial: 0.25, maximum: 4)
        XCTAssertEqual((0..<7).map { _ in b.nextDelay() }, [0.25, 0.5, 1, 2, 4, 4, 4])
        b.reset()
        XCTAssertEqual(b.nextDelay(), 0.25)
    }

    func testDeadZone() {
        XCTAssertTrue(StickMath.applyDeadZone(x: 0.05, y: 0.05, deadZone: 0.1) == (0, 0))
        let edge = StickMath.applyDeadZone(x: 1, y: 0, deadZone: 0.1)
        XCTAssertEqual(edge.x, 1, accuracy: 1e-9)
        let mid = StickMath.applyDeadZone(x: 0.55, y: 0, deadZone: 0.1)
        XCTAssertEqual(mid.x, 0.5, accuracy: 1e-9)
        let over = StickMath.applyDeadZone(x: 3, y: 4, deadZone: 0)
        XCTAssertEqual((over.x * over.x + over.y * over.y).squareRoot(), 1, accuracy: 1e-9)
        XCTAssertTrue(StickMath.applyDeadZone(x: .nan, y: 0, deadZone: 0.1) == (0, 0))
    }

    func testWPILibYConvention() {
        XCTAssertTrue(StickMath.toWPILib(x: 0.2, up: 1) == (0.2, -1))
        XCTAssertTrue(StickMath.toWPILib(x: 0, up: 0) == (0, 0))
    }

    func testSnapshotNormalizes() {
        let s = InputSnapshot(axes: [2, -3, .infinity], buttons: Array(repeating: true, count: 20))
        XCTAssertEqual(s.axes, [1, -1, 0, 0])
        XCTAssertEqual(s.buttons.count, 12)
    }

    func testPOVAngles() {
        func a(_ u: Bool, _ r: Bool, _ d: Bool, _ l: Bool) -> Int {
            InputSnapshot.povAngle(up: u, right: r, down: d, left: l)
        }
        XCTAssertEqual(a(false, false, false, false), -1)
        XCTAssertEqual(a(true, false, false, false), 0)
        XCTAssertEqual(a(true, true, false, false), 45)
        XCTAssertEqual(a(false, true, false, false), 90)
        XCTAssertEqual(a(false, true, true, false), 135)
        XCTAssertEqual(a(false, false, true, false), 180)
        XCTAssertEqual(a(false, false, true, true), 225)
        XCTAssertEqual(a(false, false, false, true), 270)
        XCTAssertEqual(a(true, false, false, true), 315)
        XCTAssertEqual(a(true, false, true, false), -1, "opposites cancel")
        XCTAssertEqual(a(true, true, false, true), 0, "left+right cancel, up remains")
    }

    func testPOVNormalizesAndCountsAsInput() {
        XCTAssertEqual(InputSnapshot(pov: 100).pov, -1)
        XCTAssertEqual(InputSnapshot(pov: 360).pov, -1)
        XCTAssertEqual(InputSnapshot(pov: 135).pov, 135)
        XCTAssertFalse(InputSnapshot(pov: 90).isNeutral)
        XCTAssertEqual(InputSnapshot(pov: 90).zeroed.pov, -1)
    }

    func testNeutralLatchHoldsUntilInputReleased() {
        var latch = NeutralLatch()
        let held = InputSnapshot(axes: [0, -1, 0, 0], buttons: [true, false])
        XCTAssertEqual(latch.filter(held), .zero(buttonCount: 2, source: .touch))
        XCTAssertEqual(latch.filter(held).isNeutral, true)
        XCTAssertEqual(latch.filter(.zero(buttonCount: 2, source: .touch)).isNeutral, true)
        XCTAssertEqual(latch.filter(held), held)
        latch.arm()
        XCTAssertEqual(latch.filter(held).isNeutral, true)
    }

    func testLayoutStoreRoundTripAndDefaults() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LayoutStore(directory: dir)
        let defaults = store.load()
        XCTAssertEqual(defaults.layouts.count, 2)

        var custom = ControllerLayout(name: "Shooter", columns: 9,
                                      buttons: (1...15).map { ButtonSpec(label: "\($0)") }, deadZone: 0.9)
        XCTAssertEqual(custom.buttons.count, 12)
        XCTAssertEqual(custom.columns, 6)
        XCTAssertEqual(custom.deadZone, 0.5)
        custom.name = "Shooter"
        let doc = LayoutStore.Document(layouts: [custom], selectedID: custom.id)
        try store.save(doc)
        XCTAssertEqual(store.load(), doc)

        try Data("garbage".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load().layouts.count, 2)
    }

    func testURLBuilding() {
        XCTAssertEqual(NT4Client.url(host: "172.30.0.1", port: 5810, clientName: "Fether-Driver's iPhone")?.absoluteString,
                       "ws://172.30.0.1:5810/nt/Fether-Driver%27s%20iPhone")
        XCTAssertEqual(NT4Client.url(host: "localhost", port: 5810, clientName: "a@b")?.absoluteString,
                       "ws://localhost:5810/nt/a-b")
    }

    func testRobotLogParsingSkipsMalformedEntries() {
        let lines = RobotLogLine.parse(["1\tinfo\thello\tworld", "x\tinfo\tbad", "2\tnope\tbad", "short", "3\terror\t"])
        XCTAssertEqual(lines, [RobotLogLine(seq: 1, level: .info, text: "hello\tworld"),
                               RobotLogLine(seq: 3, level: .error, text: "")])
    }

    func testLogBookDedupesRestartsAndCaps() {
        var book = LogBook()
        book.ingest([RobotLogLine(seq: 1, level: .info, text: "a"), RobotLogLine(seq: 2, level: .info, text: "b")])
        book.ingest([RobotLogLine(seq: 1, level: .info, text: "a"), RobotLogLine(seq: 2, level: .info, text: "b"),
                     RobotLogLine(seq: 3, level: .warn, text: "c")])
        XCTAssertEqual(book.entries.map(\.text), ["a", "b", "c"])
        // Sequence goes backwards: robot code restarted.
        book.ingest([RobotLogLine(seq: 1, level: .info, text: "boot")])
        XCTAssertEqual(book.entries.map(\.text).suffix(2), ["Robot log restarted (robot code restarted)", "boot"])
        for i in 0..<(LogBook.limit + 20) { book.appendApp(.debug, "x\(i)") }
        XCTAssertEqual(book.entries.count, LogBook.limit)
        XCTAssertEqual(book.entries.last?.text, "x\(LogBook.limit + 19)")
        XCTAssertTrue(book.exportText(minLevel: .error).isEmpty)
    }

    func testControlBoxDisableKeepsMode() {
        let box = ControlBox(ControlState(mode: .auto, enabled: true))
        box.disable()
        XCTAssertEqual(box.current, ControlState(mode: .auto, enabled: false))
    }

    func testNT4ValueDecodesAllTypes() {
        XCTAssertEqual(NT4Value(typeCode: 20, payload: .array([.string("a"), .string("b")])), .stringArray(["a", "b"]))
        XCTAssertEqual(NT4Value(typeCode: 4, payload: .string("x")), .string("x"))
        XCTAssertEqual(NT4Value(typeCode: 17, payload: .array([.int(1), .double(2.5)])), .doubleArray([1, 2.5]))
        XCTAssertNil(NT4Value(typeCode: 20, payload: .array([.string("a"), .int(1)])))
        XCTAssertNil(NT4Value(typeCode: 99, payload: .nil_))
    }
}
