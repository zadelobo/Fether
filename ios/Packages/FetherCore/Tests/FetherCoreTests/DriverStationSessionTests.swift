import XCTest
@testable import FetherCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A stand-in for MrcCommDaemon on localhost: answers each control packet with a status packet
/// (echoing the control byte and the time tag) while `replying` is set, and runs a console server.
final class FakeRobot: @unchecked Sendable {
    let lock = NSLock()
    var received: [[UInt8]] = []
    var consoleIn: [UInt8] = []
    var replying = true
    var codeRunning = true
    var consoleClient: Int32 = -1
    let udp: Int32
    let tcp: Int32
    let udpPort: UInt16
    let tcpPort: UInt16

    init() {
        #if canImport(Glibc)
        udp = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        tcp = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        udp = socket(AF_INET, SOCK_DGRAM, 0)
        tcp = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var one: Int32 = 1
        setsockopt(tcp, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        udpPort = Self.bind(udp)
        tcpPort = Self.bind(tcp)
        listen(tcp, 4)
        Thread.detachNewThread { [self] in udpLoop() }
        Thread.detachNewThread { [self] in tcpLoop() }
    }

    static func bind(_ s: Int32) -> UInt16 {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            #if canImport(Glibc)
            Glibc.bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            #else
            Darwin.bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            #endif
        } }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &len) } }
        return UInt16(bigEndian: a.sin_port)
    }

    static func status(sequence: UInt16, control: UInt8, echo: UInt64?, codeRunning: Bool = true) -> [UInt8] {
        var body: [UInt8] = [3, 0x35, 0x1f, 0x40] // battery 8.0 V
        if let e = echo {
            body += [17, 0x33]
            DSWire.appendBE(e, to: &body)
            DSWire.appendBE(e, to: &body)
        }
        var h = [UInt8](repeating: 0, count: 16)
        h[0] = UInt8(sequence >> 8); h[1] = UInt8(sequence & 0xff); h[2] = 2; h[3] = control; h[4] = codeRunning ? 0x61 : 0; h[15] = codeRunning ? control : 0
        DSWire.appendLE(DSWire.crc32c(body), to: &h)
        DSWire.appendLE(DSWire.crc32c(h), to: &h)
        return h + body
    }

    private func udpLoop() {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = buf.withUnsafeMutableBytes { b in
                withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(udp, b.baseAddress, b.count, 0, $0, &len)
                } }
            }
            guard n > 0 else { return }
            let p = Array(buf[0..<n])
            lock.lock(); received.append(p); let reply = replying; let code = codeRunning; lock.unlock()
            guard reply else { continue }
            var echo: UInt64?
            if let tags = DSWire.tags(p[32...]), let t = tags.first(where: { $0.id == 0x32 }) {
                echo = DSWire.readBE(t.payload, t.payload.startIndex)
            }
            let s = Self.status(sequence: UInt16(p[0]) << 8 | UInt16(p[1]), control: p[3], echo: echo, codeRunning: code)
            _ = s.withUnsafeBytes { b in
                withUnsafePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(udp, b.baseAddress, b.count, 0, $0, len)
                } }
            }
        }
    }

    private func tcpLoop() {
        while true {
            let c = accept(tcp, nil, nil)
            guard c >= 0 else { return }
            lock.lock(); consoleClient = c; lock.unlock()
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = buf.withUnsafeMutableBytes { recv(c, $0.baseAddress, $0.count, 0) }
                guard n > 0 else { break }
                lock.lock(); consoleIn += buf[0..<n]; lock.unlock()
            }
        }
    }

    func sendConsole(_ bytes: [UInt8]) {
        lock.lock(); let c = consoleClient; lock.unlock()
        _ = bytes.withUnsafeBytes { send(c, $0.baseAddress, $0.count, 0) }
    }

    func setReplying(_ r: Bool) { lock.lock(); replying = r; lock.unlock() }
    func setCodeRunning(_ r: Bool) { lock.lock(); codeRunning = r; lock.unlock() }
    var packets: [[UInt8]] { lock.lock(); defer { lock.unlock() }; return received }
    var console: [UInt8] { lock.lock(); defer { lock.unlock() }; return consoleIn }

    func close() {
        shutdown(udp, Int32(SHUT_RDWR)); shutdown(tcp, Int32(SHUT_RDWR))
        _ = { () -> Int32 in
            #if canImport(Glibc)
            Glibc.close(udp); return Glibc.close(tcp)
            #else
            Darwin.close(udp); return Darwin.close(tcp)
            #endif
        }()
    }
}

final class DriverStationSessionTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        let lock = NSLock()
        var states: [ConnectionState] = []
        var console: [(LogLevel, String)] = []
        func add(_ s: ConnectionState) { lock.lock(); states.append(s); lock.unlock() }
        func add(_ l: LogLevel, _ t: String) { lock.lock(); console.append((l, t)); lock.unlock() }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return console.map(\.1) }
        var connected: Bool { lock.lock(); defer { lock.unlock() }; return states.last?.isConnected ?? false }
    }

    func wait(_ what: String, timeout: TimeInterval = 3, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(cond(), "timed out waiting for \(what)")
    }

    func makeSession(_ robot: FakeRobot, _ rec: Recorder, heartbeatTimeout: TimeInterval? = nil) -> DriverStationSession {
        let s = DriverStationSession(host: "127.0.0.1", udpPort: robot.udpPort, tcpPort: robot.tcpPort, localUDPPort: 0,
                                     heartbeatTimeout: heartbeatTimeout)
        s.onStateChange = { rec.add($0) }
        s.onConsole = { rec.add($0, $1) }
        return s
    }

    func enabledBit(_ p: [UInt8]) -> Bool { p[3] & 0x04 != 0 }

    func testConnectsSends50HzAndReportsRTTAndBattery() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        s.start()
        wait("connected") { rec.connected }
        let n0 = robot.packets.count
        Thread.sleep(forTimeInterval: 1.0)
        let rate = Double(robot.packets.count - n0)
        XCTAssertEqual(rate, 50, accuracy: 6, "packets per second")
        wait("rtt") { if case .connected(let r?) = s.sync({ s.state }) { return r >= 0 && r < 100 }; return false }
        XCTAssertEqual(s.sync { s.lastStatus?.batteryVolts }, 8.0)
        // Every packet carries the Fether joystick (one 0x2c tag) and valid CRCs.
        for p in robot.packets.suffix(10) {
            XCTAssertEqual(DSWire.readLE32(p, 28), DSWire.crc32c(p[0..<28]))
            XCTAssertEqual(DSWire.tags(p[32...])?.filter { $0.id == 0x2c }.count, 1)
            XCTAssertEqual(p[4] & 0x0c, 0)
        }
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testEnableOnlyWhileRobotReplies() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        s.start()
        wait("connected") { rec.connected }
        s.control.set(ControlState(mode: .teleop, enabled: true))
        wait("enabled on the wire") { robot.packets.last.map(enabledBit) ?? false }
        // Replies stop: within the enable window, Enabled stops going out, then the session
        // drops to connecting and forces the request off.
        robot.setReplying(false)
        let stopped = Date()
        wait("disabled on the wire", timeout: 1) { !(robot.packets.last.map(enabledBit) ?? true) }
        XCTAssertLessThan(Date().timeIntervalSince(stopped), DriverStationSession.enableWindow + 0.1)
        wait("connecting") { !rec.connected }
        XCTAssertFalse(s.control.current.enabled)
        // Replies resume: connected again but still disabled until the driver enables.
        robot.setReplying(true)
        wait("reconnected") { rec.connected }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(robot.packets.suffix(5).contains(where: enabledBit))
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testRobotCodeStoppingDisables() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        let told = expectation(description: "told about the forced disable, once")
        told.assertForOverFulfill = true
        s.onForcedDisable = { XCTAssertEqual($0, .robotCodeStopped); told.fulfill() }
        s.start()
        wait("connected") { rec.connected }
        s.control.set(ControlState(mode: .teleop, enabled: true))
        wait("enabled on the wire") { robot.packets.last.map(enabledBit) ?? false }
        robot.setCodeRunning(false)
        wait("disabled on the wire") { !(robot.packets.last.map(enabledBit) ?? true) }
        XCTAssertFalse(s.control.current.enabled)
        wait(for: [told], timeout: 2)
        robot.setCodeRunning(true)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(robot.packets.suffix(5).contains(where: enabledBit), "stays disabled for the new program")
        XCTAssertTrue(rec.connected)
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    /// Calls `heartbeat()` from its own thread, like the app's main thread, until frozen.
    final class Beater: @unchecked Sendable {
        private let lock = NSLock()
        private var beating = true, running = true
        init(_ s: DriverStationSession) {
            Thread.detachNewThread { [self] in
                while true {
                    lock.lock(); let b = beating, r = running; lock.unlock()
                    guard r else { return }
                    if b { s.heartbeat() }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        }
        func setBeating(_ b: Bool) { lock.lock(); beating = b; lock.unlock() }
        func stop() { lock.lock(); running = false; lock.unlock() }
    }

    func testFrozenAppDisablesAndStaysDisabled() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec, heartbeatTimeout: DriverStationSession.appHeartbeatTimeout)
        let told = expectation(description: "told: the freeze, then the queued Enable")
        told.expectedFulfillmentCount = 2
        s.onForcedDisable = { XCTAssertEqual($0, .appStalled); told.fulfill() }
        let app = Beater(s); defer { app.stop() }
        s.start()
        wait("connected") { rec.connected }
        s.input.set(InputSnapshot(axes: [0, 0, 0, 0])) // neutral, releases the latch
        s.control.set(ControlState(mode: .teleop, enabled: true))
        Thread.sleep(forTimeInterval: 0.1)
        s.input.set(InputSnapshot(axes: [0, -1, 0, 0]))
        func axesZero(_ p: [UInt8]) -> Bool {
            DSWire.tags(p[32...])!.first { $0.id == 0x2c }!.payload.dropFirst().prefix(12).allSatisfy { $0 == 0 }
        }
        wait("driving") { robot.packets.last.map { self.enabledBit($0) && !axesZero($0) } ?? false }
        // A live app stays enabled, well past the timeout.
        let n = robot.packets.count
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(robot.packets[n...].allSatisfy(enabledBit), "stays enabled while the app is alive")

        // It freezes with the stick held forward.
        app.setBeating(false)
        let frozen = Date()
        wait("disabled on the wire", timeout: 1) { !(robot.packets.last.map(enabledBit) ?? true) }
        XCTAssertLessThan(Date().timeIntervalSince(frozen), DriverStationSession.appHeartbeatTimeout + 0.1)
        wait("zero sticks", timeout: 1) { robot.packets.last.map(axesZero) ?? false }
        XCTAssertFalse(s.control.current.enabled)
        XCTAssertTrue(rec.connected, "the link itself is fine")

        // It thaws, and an Enable tapped during the freeze arrives at once: ignored.
        let thawed = robot.packets.count
        app.setBeating(true)
        Thread.sleep(forTimeInterval: 0.1)
        s.control.set(ControlState(mode: .teleop, enabled: true))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(robot.packets[thawed...].contains(where: enabledBit), "a queued Enable does nothing")
        wait(for: [told], timeout: 2)

        // Enabling on purpose works again, and the held stick still waits for neutral.
        s.control.set(ControlState(mode: .teleop, enabled: true))
        wait("enabled again") { robot.packets.last.map(enabledBit) ?? false }
        XCTAssertTrue(axesZero(robot.packets.last!))
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testSuspendSendsDisabledZeroAndStops() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        s.start()
        wait("connected") { rec.connected }
        s.control.set(ControlState(mode: .auto, enabled: true))
        s.input.set(InputSnapshot(axes: [0, 0, 0, 0])) // neutral, releases the latch
        Thread.sleep(forTimeInterval: 0.1)
        s.input.set(InputSnapshot(axes: [1, -1, 0, 0]))
        wait("driving") { (robot.packets.last.map(self.enabledBit) ?? false) && robot.packets.last![3] & 0x03 == 1 }
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
        wait("final disabled packet received", timeout: 1) { !(robot.packets.last.map(self.enabledBit) ?? true) }
        let last = robot.packets.last!
        let tag = DSWire.tags(last[32...])!.first { $0.id == 0x2c }!.payload
        XCTAssertTrue(tag.dropFirst().prefix(12).allSatisfy { $0 == 0 }, "zero axes")
        let n = robot.packets.count
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(robot.packets.count, n, "nothing sent after suspend")
        XCTAssertFalse(s.control.current.enabled)
    }

    func testNeutralLatchHoldsAHeldStickAfterConnect() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        s.input.set(InputSnapshot(axes: [0, -1, 0, 0])) // held full forward through the connect
        s.start()
        wait("connected") { rec.connected }
        Thread.sleep(forTimeInterval: 0.2)
        let tag = DSWire.tags(robot.packets.last![32...])!.first { $0.id == 0x2c }!.payload
        XCTAssertTrue(tag.dropFirst().prefix(12).allSatisfy { $0 == 0 })
        s.input.set(InputSnapshot())
        Thread.sleep(forTimeInterval: 0.1)
        s.input.set(InputSnapshot(axes: [0, -1, 0, 0]))
        wait("stick through") {
            guard let p = robot.packets.last, let t = DSWire.tags(p[32...])?.first(where: { $0.id == 0x2c }) else { return false }
            return t.payload[t.payload.startIndex + 3] == 0x80 // axis 1 = -32767 (0x8001)
        }
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testConsoleSendsDescriptorAndDeliversLinesOnce() {
        let robot = FakeRobot(); defer { robot.close() }
        let rec = Recorder()
        let s = makeSession(robot, rec)
        s.start()
        let want = DSConsoleFrame.connectSequence([FetherGamepad.descriptor])
        wait("connect sequence") { robot.console.starts(with: want) }
        func printFrame(_ seq: UInt16, _ text: String) -> [UInt8] {
            var p: [UInt8] = [0, 0, 0, 0]
            DSWire.appendBE(seq, to: &p)
            return DSConsoleFrame.frame(0x0c, p + Array(text.utf8))
        }
        robot.sendConsole(printFrame(7, "hello") + printFrame(7, "hello") + [0, 0] + printFrame(8, "world\n"))
        wait("lines") { rec.lines.count >= 2 }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(rec.lines, ["hello", "world"])
        let done = expectation(description: "suspended")
        s.suspend { done.fulfill() }
        wait(for: [done], timeout: 2)
    }
}
