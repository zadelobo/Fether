import XCTest
@testable import FetherCore

final class LogicTests: XCTestCase {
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

    func testControlBoxDisableKeepsMode() {
        let box = ControlBox(ControlState(mode: .auto, enabled: true))
        box.disable()
        XCTAssertEqual(box.current, ControlState(mode: .auto, enabled: false))
    }

    func testLogBookCapsAndExports() {
        var book = LogBook()
        book.appendRobot(.warn, "robot line")
        book.appendApp(.info, "app line")
        XCTAssertEqual(book.entries.map(\.origin), [.robot, .app])
        XCTAssertTrue(book.exportText(minLevel: .warn).hasSuffix("WARN [robot] robot line"))
        for i in 0..<(LogBook.limit + 20) { book.appendApp(.debug, "x\(i)") }
        XCTAssertEqual(book.entries.count, LogBook.limit)
        XCTAssertEqual(book.entries.last?.text, "x\(LogBook.limit + 19)")
        XCTAssertTrue(book.exportText(minLevel: .error).isEmpty)
    }
}
