import XCTest
@testable import PhoneDriveCore

/// In-memory transport that plays a minimal NT4 server.
final class FakeTransport: NT4Transport, @unchecked Sendable {
    var onEvent: (@Sendable (TransportEvent) -> Void)?
    var supportsPing: Bool { true }
    let lock = NSLock()
    var texts: [String] = []
    var binaries: [[UInt8]] = []
    var closed = false
    var autoReplyTimeSync = true
    var answerPings = true
    let serverClockOffset: Int64 = 5_000_000

    func connect(url: URL, subprotocols: [String]) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            self.onEvent?(.opened(subprotocol: subprotocols.first))
        }
    }

    func sendText(_ text: String) { lock.lock(); texts.append(text); lock.unlock() }

    func sendBinary(_ bytes: [UInt8]) {
        lock.lock(); binaries.append(bytes); let reply = autoReplyTimeSync; lock.unlock()
        guard reply, let msgs = try? NT4Wire.decodeBinaryFrame(bytes),
              let rtt = msgs.first(where: { $0.id == -1 }) else { return }
        var w = MessagePackWriter()
        w.writeArrayHeader(4)
        w.write(Int64(-1))
        w.write(MonotonicClock.nowMicros() + serverClockOffset)
        w.write(unsigned: 2)
        w.write(rtt.value.int64 ?? 0)
        let out = w.bytes
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.002) { self.onEvent?(.binary(out)) }
    }

    func sendPing(_ pong: @escaping @Sendable (String?) -> Void) {
        lock.lock(); let answer = answerPings; lock.unlock()
        if answer { DispatchQueue.global().async { pong(nil) } }
    }

    func close() { lock.lock(); closed = true; lock.unlock() }

    func simulateDrop() { onEvent?(.closed("test drop")) }

    var valueMessages: [NT4BinaryMessage] {
        lock.lock(); defer { lock.unlock() }
        return binaries.flatMap { (try? NT4Wire.decodeBinaryFrame($0)) ?? [] }.filter { $0.id != -1 }
    }
}

final class ClientTests: XCTestCase {
    final class Factory: @unchecked Sendable {
        let lock = NSLock()
        var made: [FakeTransport] = []
        var configure: (FakeTransport) -> Void = { _ in }
        func make() -> NT4Transport {
            let t = FakeTransport()
            configure(t)
            lock.lock(); made.append(t); lock.unlock()
            return t
        }
        var last: FakeTransport? { lock.lock(); defer { lock.unlock() }; return made.last }
        var count: Int { lock.lock(); defer { lock.unlock() }; return made.count }
    }

    func waitUntil(_ timeout: TimeInterval = 3, _ cond: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !cond() && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertTrue(cond(), "condition not met in \(timeout) s", file: file, line: line)
    }

    func makeSession(_ factory: Factory) -> DriveSession {
        var cfg = NT4Client.Configuration(host: "test", clientName: "PhoneDrive-test")
        cfg.connectTimeout = 0.5
        let client = NT4Client(configuration: cfg, makeTransport: factory.make)
        return DriveSession(client: client)
    }

    func testPublishesAfterSyncWithServerTimestamps() throws {
        let f = Factory()
        let s = makeSession(f)
        s.input.set(InputSnapshot(axes: [0, 0, 0, 0], buttons: [false, false]))
        s.start()
        waitUntil { (f.last?.valueMessages.count ?? 0) > 10 }
        s.suspend()
        let t = try XCTUnwrap(f.last)

        // Publish announcements went out once, after the first RTT exchange.
        XCTAssertEqual(t.texts.count, 1)
        let pubs = try JSONSerialization.jsonObject(with: Data(t.texts[0].utf8)) as! [[String: Any]]
        let names = pubs.compactMap { ($0["params"] as? [String: Any])?["name"] as? String }
        XCTAssertEqual(names, ["/PhoneDrive/axes", "/PhoneDrive/buttons", "/PhoneDrive/heartbeat", "/PhoneDrive/source"])
        XCTAssertEqual(t.binaries.first.flatMap { try? NT4Wire.decodeBinaryFrame($0) }?.first?.id, -1,
                       "first binary frame must be the RTT request")

        // Timestamps are in the server time base (fake server runs 5 s ahead).
        let msgs = t.valueMessages
        XCTAssertGreaterThan(msgs[0].timestampMicros, MonotonicClock.nowMicros() + 4_000_000)

        // Heartbeat strictly increases; source sent once per connection.
        let beats = msgs.filter { $0.id == 3 }.compactMap { $0.value.int64 }
        XCTAssertEqual(beats, Array(1...Int64(beats.count)))
        XCTAssertEqual(msgs.filter { $0.id == 4 }.map(\.value), [.string("touch")])
    }

    func testHeldInputIsZeroUntilReleasedAfterConnect() throws {
        let f = Factory()
        let s = makeSession(f)
        s.input.set(InputSnapshot(axes: [0, -1, 0, 0], buttons: [true]))
        s.start()
        waitUntil { (f.last?.valueMessages.filter { $0.id == 1 }.count ?? 0) >= 5 }
        let axesWhileHeld = f.last!.valueMessages.filter { $0.id == 1 }.map(\.value)
        XCTAssertTrue(axesWhileHeld.allSatisfy { $0 == .array([.double(0), .double(0), .double(0), .double(0)]) })

        s.input.set(.zero(buttonCount: 1, source: .touch))
        Thread.sleep(forTimeInterval: 0.06)
        s.input.set(InputSnapshot(axes: [0, -1, 0, 0], buttons: [true]))
        waitUntil { f.last!.valueMessages.contains { $0.id == 1 && $0.value == .array([.double(0), .double(-1), .double(0), .double(0)]) } }

        // Suspend sends a final zero frame.
        let expectation = expectation(description: "suspended")
        s.suspend { expectation.fulfill() }
        wait(for: [expectation], timeout: 2)
        let last = f.last!.valueMessages.last(where: { $0.id == 1 })
        XCTAssertEqual(last?.value, .array([.double(0), .double(0), .double(0), .double(0)]))
        XCTAssertTrue(f.last!.closed)
    }

    func testReconnectsAfterDropAndStartsFromZero() throws {
        let f = Factory()
        let s = makeSession(f)
        s.start()
        waitUntil { (f.last?.valueMessages.count ?? 0) > 3 }
        s.input.set(InputSnapshot(axes: [0.5, 0, 0, 0], buttons: []))
        waitUntil { f.last!.valueMessages.contains { $0.id == 1 && $0.value == .array([.double(0.5), .double(0), .double(0), .double(0)]) } }

        let first = f.last!
        first.simulateDrop()
        waitUntil { f.count >= 2 && (f.last?.valueMessages.count ?? 0) > 3 }
        let second = f.last!
        XCTAssertFalse(first === second)
        // Stick still held at 0.5 across the reconnect: the new connection publishes zeros.
        let axes = second.valueMessages.filter { $0.id == 1 }.map(\.value)
        XCTAssertTrue(axes.allSatisfy { $0 == .array([.double(0), .double(0), .double(0), .double(0)]) })
        XCTAssertEqual(second.valueMessages.filter { $0.id == 4 }.count, 1, "source re-sent on new connection")
        s.suspend()
    }

    func testTimesOutWhenServerNeverAnswersTimeSync() {
        let f = Factory()
        f.configure = { $0.autoReplyTimeSync = false }
        let s = makeSession(f)
        let states = StateLog()
        s.onStateChange = { states.append($0) }
        s.start()
        waitUntil(3) { f.count >= 2 }
        XCTAssertTrue(f.made[0].closed)
        XCTAssertTrue(f.made[0].valueMessages.isEmpty, "no values before clock sync")
        XCTAssertFalse(states.all.contains { $0.isConnected })
        s.suspend()
    }

    func testMissingPongDropsConnection() {
        let f = Factory()
        f.configure = { $0.answerPings = false }
        let s = makeSession(f)
        s.start()
        waitUntil { (f.made.first?.valueMessages.count ?? 0) > 0 }
        waitUntil(3) { f.count >= 2 }
        XCTAssertTrue(f.made[0].closed)
        s.suspend()
    }
}

final class StateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [ConnectionState] = []
    func append(_ s: ConnectionState) { lock.lock(); states.append(s); lock.unlock() }
    var all: [ConnectionState] { lock.lock(); defer { lock.unlock() }; return states }
}
