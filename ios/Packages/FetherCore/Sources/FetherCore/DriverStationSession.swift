import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// One of the robot's published versions (console tag 0x1c, bus 31 device 0), e.g. name
/// "Robot Controller", version "limelightosr-2027.0.0-beta15". For display only.
public struct RobotVersion: Equatable, Sendable {
    public var name: String
    public var version: String
    public init(name: String, version: String) { self.name = name; self.version = version }
}

/// The phone as the robot's Driver Station: a 50 Hz control loop on UDP 1110 (enable, mode and
/// one Xbox-style joystick), robot status from the replies, and the robot's console over TCP 1740.
///
/// Safety, on top of the robot's own 125 ms Driver Station timeout:
/// - Enabled goes out only while robot replies are arriving (`enableWindow`).
/// - Every (re)connect, a lost connection, robot code stopping and `suspend()` force enabled off
///   and re-arm the neutral latch, so the driver must enable again and a held stick sends zero
///   until released. (The daemon itself keeps a robot enabled through a robot-code restart.)
/// - The encoder cannot set the restart/reboot request bits, FMS, timed match or e-stop.
///
/// All state lives on `queue`; public methods are safe to call from any thread.
public final class DriverStationSession: @unchecked Sendable {
    public static let period: TimeInterval = 0.020
    /// No reply for this long means the robot is gone.
    public static let statusTimeout: TimeInterval = 0.5
    /// Enabled is only sent if a reply arrived at most this long ago.
    public static let enableWindow: TimeInterval = 0.25
    static let timeTagInterval: Int64 = 500_000
    /// Replies that are all of an unsupported protocol, for this long with none accepted and at
    /// least `mismatchMinReplies` of them, make the state `.protocolMismatch`. A stray datagram
    /// or a burst of noise cannot reach either bar.
    public static let mismatchWindow: TimeInterval = 1.0
    public static let mismatchMinReplies = 10
    /// The local UDP port. MrcCommDaemon treats a packet from a different source port as a
    /// second Driver Station and ignores it until the first has been silent for 5 s, so a
    /// fixed port lets a restarted session (app back in the foreground) take over at once.
    public static let localUDPPort: UInt16 = 1150

    public let queue = DispatchQueue(label: "fether.ds")
    public let input: InputBox
    /// Enable / mode request. Forced disabled on every (re)connect, on connection loss and on suspend.
    public let control: ControlBox

    /// Called on `queue`.
    public var onStateChange: (@Sendable (ConnectionState) -> Void)?
    /// Every robot reply; called on `queue`.
    public var onStatus: (@Sendable (DSStatus) -> Void)?
    /// New robot console lines (prints, warnings, errors, alerts), once each; called on `queue`.
    public var onConsole: (@Sendable (LogLevel, String) -> Void)?
    /// The robot's published versions, whenever they change, in the order first seen; called on
    /// `queue`. Display only: nothing in the session acts on them.
    public var onRobotVersions: (@Sendable ([RobotVersion]) -> Void)?
    /// Diagnostics; called on `queue`.
    public var onLog: (@Sendable (String) -> Void)?

    public private(set) var state: ConnectionState = .disconnected
    /// The last reply, for diagnostics and tests.
    public private(set) var lastStatus: DSStatus?
    /// Datagrams of an unsupported protocol, and corrupt ones, since `start()`; for diagnostics
    /// and tests. Neither is ever acted on.
    public private(set) var robotVersions: [RobotVersion] = []
    public private(set) var unsupportedReplies = 0
    public private(set) var corruptReplies = 0

    private var host: String
    private let descriptors: [DSJoystickDescriptor]
    private let udpPort: UInt16
    private let tcpPort: UInt16
    private let localPort: UInt16
    private var udp: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var address: sockaddr_in?
    private var resolving = false
    private var lastResolveAttempt: Int64 = -(1 << 40)
    private var sequence: UInt16 = 0
    private var lastTimeTag: Int64 = -(1 << 40)
    private var lastReplyAt: Int64?
    private var unsupportedSince: Int64?
    private var lastUnsupportedAt: Int64?
    private var unsupportedRun = 0
    private var rttMillis: Double?
    private var latch = NeutralLatch()
    private var deduper = DSConsoleDeduper()
    private var console: DSConsoleLink?
    private var active = false
    private let startMicros = MonotonicClock.nowMicros()

    public init(host: String, input: InputBox = InputBox(), control: ControlBox = ControlBox(),
                descriptors: [DSJoystickDescriptor] = [FetherGamepad.descriptor],
                udpPort: UInt16 = DSWire.udpPort, tcpPort: UInt16 = DSWire.tcpPort,
                localUDPPort: UInt16 = DriverStationSession.localUDPPort) {
        self.host = host
        self.localPort = localUDPPort
        self.udpPort = udpPort
        self.tcpPort = tcpPort
        self.input = input
        self.control = control
        self.descriptors = descriptors
    }

    /// Opens the sockets and starts the 50 Hz loop.
    public func start() {
        queue.async { [self] in
            guard !active else { return }
            active = true
            control.disable()
            latch.arm()
            setState(.connecting)
            openUDP()
            let c = DSConsoleLink(host: host, port: tcpPort, connectSequence: DSConsoleFrame.connectSequence(descriptors))
            c.onMessage = { [weak self] m in self?.queue.async { self?.handleConsole(m) } }
            c.onLog = { [weak self] s in self?.queue.async { self?.onLog?(s) } }
            c.start()
            console = c
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: Self.period, leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    /// Sends one disabled, zero-input packet, stops the loop and closes both sockets.
    /// Call when the app leaves the foreground.
    public func suspend(completion: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            if active {
                active = false
                timer?.cancel(); timer = nil
                control.disable()
                latch.arm()
                send(enabled: false, input: input.current.zeroed, timeTag: nil)
                closeUDP()
                console?.stop(); console = nil
                lastReplyAt = nil
                clearUnsupportedRun()
                robotVersions = []
                setState(.disconnected)
            }
            completion?()
        }
    }

    public func setHost(_ host: String) {
        queue.async { [self] in
            guard host != self.host else { return }
            self.host = host
            address = nil
            lastResolveAttempt = -(1 << 40)
            console?.setHost(host)
        }
    }

    /// Holds output at zero until the input has been neutral once. Call when the input device
    /// changes, so a held stick or trigger on the new device cannot move the robot.
    public func requireNeutral() {
        queue.async { [self] in latch.arm() }
    }

    /// Runs a block on the session queue and returns its result (tests and diagnostics).
    public func sync<T>(_ body: () -> T) -> T { queue.sync(execute: body) }

    // MARK: Loop

    private func tick() {
        guard active else { return }
        let now = MonotonicClock.nowMicros()
        if state.isConnected, let last = lastReplyAt, now - last > Int64(Self.statusTimeout * 1e6) {
            onLog?("robot stopped replying")
            lastReplyAt = nil
            rttMillis = nil
            control.disable()
            latch.arm()
            setState(.connecting)
            address = nil // the robot may have moved (DHCP, network change)
        }
        if state == .protocolMismatch, let last = lastUnsupportedAt, now - last > Int64(Self.statusTimeout * 1e6) {
            // The unsupported replies stopped: that is silence again, not a mismatch.
            clearUnsupportedRun()
            setState(.connecting)
        }
        guard address != nil else { resolve(now: now); return }
        let fresh = lastReplyAt.map { now - $0 <= Int64(Self.enableWindow * 1e6) } ?? false
        let c = control.current
        var timeTag: UInt64?
        if now - lastTimeTag >= Self.timeTagInterval { timeTag = UInt64(now); lastTimeTag = now }
        send(enabled: c.enabled && state.isConnected && fresh, input: latch.filter(input.current), timeTag: timeTag)
    }

    private func send(enabled: Bool, input: InputSnapshot, timeTag: UInt64?) {
        guard udp >= 0, var addr = address else { return }
        sequence &+= 1
        let c = control.current
        let packet = DSControlPacket.encode(sequence: sequence, control: DSControlWord(mode: c.mode, enabled: enabled),
                                            timestampMicros: UInt64(max(0, MonotonicClock.nowMicros() - startMicros)),
                                            joysticks: [FetherGamepad.joystick(input)], timeTagMicros: timeTag)
        let sent = packet.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(udp, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent < 0 { address = nil }
    }

    private func handleReply(_ bytes: [UInt8]) {
        guard active else { return }
        let now = MonotonicClock.nowMicros()
        let s: DSStatus
        switch DSStatus.classify(bytes) {
        case let .accepted(accepted):
            s = accepted
        case let .unsupported(versionByte):
            noteUnsupported(versionByte: versionByte, now: now)
            return
        case .corrupt:
            corruptReplies += 1
            return
        }
        clearUnsupportedRun()
        lastReplyAt = now
        defer { lastStatus = s }
        if let e = s.timeEcho, e.echoed > 0, Int64(e.echoed) <= now {
            rttMillis = Double(now - Int64(e.echoed)) / 1000
        }
        if !state.isConnected {
            // New connection: the driver must enable again, and input starts from neutral.
            control.disable()
            latch.arm()
            onLog?("robot replying")
        } else if let previous = lastStatus, previous.codeRunning, !s.codeRunning {
            // Robot code stopped (crash, restart, deploy). Like the official Driver Station,
            // don't carry Enabled over to the program that starts next.
            control.disable()
            latch.arm()
            onLog?("robot code stopped: disabled")
        }
        let next = ConnectionState.connected(rttMillis: rttMillis)
        if next != state { setState(next) }
        onStatus?(s)
    }

    /// An unsupported reply never touches `lastReplyAt`, so enabling (which needs a fresh
    /// accepted reply) stays impossible. A long enough run of them, with no accepted reply in
    /// between, is reported as `.protocolMismatch` instead of looking like a missing robot.
    private func noteUnsupported(versionByte: UInt8, now: Int64) {
        unsupportedReplies += 1
        unsupportedRun += 1
        lastUnsupportedAt = now
        if unsupportedSince == nil { unsupportedSince = now }
        guard !state.isConnected, state != .protocolMismatch, let since = unsupportedSince,
              unsupportedRun >= Self.mismatchMinReplies,
              now - since >= Int64(Self.mismatchWindow * 1e6) else { return }
        onLog?("robot replies use an unsupported protocol (version byte 0x\(String(versionByte, radix: 16)))")
        setState(.protocolMismatch)
    }

    private func clearUnsupportedRun() {
        unsupportedSince = nil
        lastUnsupportedAt = nil
        unsupportedRun = 0
    }

    private func handleConsole(_ m: DSConsoleMessage) {
        if case let .version(bus, device, name, version) = m {
            noteVersion(bus: bus, device: device, name: name, version: version)
            return
        }
        guard active, let (level, text) = deduper.accept(m) else { return }
        onConsole?(level, text)
    }

    /// Only versions published "without a bus or device identifier" (bus 31, device 0) are kept:
    /// the device id's byte order is unproven. Text is capped and stripped of control characters.
    private func noteVersion(bus: UInt8, device: UInt32, name: String, version: String) {
        guard active, bus == 31, device == 0 else { return }
        func clean(_ t: String) -> String {
            String(String.UnicodeScalarView(t.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }).prefix(64))
        }
        let v = RobotVersion(name: clean(name), version: clean(version))
        guard !v.name.isEmpty || !v.version.isEmpty else { return }
        if let i = robotVersions.firstIndex(where: { $0.name == v.name }) {
            guard robotVersions[i] != v else { return }
            robotVersions[i] = v
        } else {
            robotVersions.append(v)
        }
        onRobotVersions?(robotVersions)
    }

    private func setState(_ s: ConnectionState) {
        state = s
        onStateChange?(s)
    }

    // MARK: Sockets

    private func openUDP() {
        let fd = socket(AF_INET, dsSockDgram, 0)
        guard fd >= 0 else { onLog?("udp socket failed"); return }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        if localPort != 0 && !dsBind(fd, port: localPort) {
            onLog?("UDP port \(localPort) is busy; using any port (the robot may ignore this session for 5 s)")
        }
        udp = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.drainUDP() }
        src.setCancelHandler { _ = dsClose(fd) }
        src.resume()
        readSource = src
    }

    private func closeUDP() {
        readSource?.cancel(); readSource = nil // closes the fd
        udp = -1
        address = nil
    }

    private func drainUDP() {
        var buf = [UInt8](repeating: 0, count: 2048)
        while udp >= 0 {
            let n = buf.withUnsafeMutableBytes { recv(udp, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { return }
            handleReply(Array(buf[0..<n]))
        }
    }

    /// Resolves the host off the queue (mDNS names can take a while), at most once a second.
    private func resolve(now: Int64) {
        guard !resolving, now - lastResolveAttempt >= 1_000_000 else { return }
        resolving = true
        lastResolveAttempt = now
        let h = host, port = udpPort
        DispatchQueue.global().async { [weak self] in
            let a = dsResolve(h, port: port)
            self?.queue.async {
                guard let self else { return }
                self.resolving = false
                if h == self.host, let a { self.address = a }
            }
        }
    }
}

/// The TCP 1740 console connection, on its own thread: connect, send the connect sequence,
/// read messages, keep the connection alive, and reconnect with backoff.
final class DSConsoleLink: @unchecked Sendable {
    var onMessage: (@Sendable (DSConsoleMessage) -> Void)?
    var onLog: (@Sendable (String) -> Void)?

    private let lock = NSLock()
    private var host: String
    private var fd: Int32 = -1
    private var running = false
    private let connectSequence: [UInt8]
    private let port: UInt16

    init(host: String, port: UInt16, connectSequence: [UInt8]) {
        self.host = host
        self.port = port
        self.connectSequence = connectSequence
    }

    func start() {
        lock.lock(); running = true; lock.unlock()
        Thread.detachNewThread { [self] in run() }
    }

    func stop() {
        lock.lock(); running = false; let s = fd; lock.unlock()
        if s >= 0 { _ = shutdown(s, Int32(SHUT_RDWR)) }
    }

    /// Drops the current connection; the loop reconnects to the new host.
    func setHost(_ h: String) {
        lock.lock(); host = h; let s = fd; lock.unlock()
        if s >= 0 { _ = shutdown(s, Int32(SHUT_RDWR)) }
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func run() {
        var backoff = Backoff(initial: 0.25, maximum: 2)
        while isRunning {
            lock.lock(); let h = host; lock.unlock()
            guard let s = dsConnectTCP(h, port: port, timeoutSeconds: 2) else {
                Thread.sleep(forTimeInterval: backoff.nextDelay())
                continue
            }
            lock.lock()
            if !running { lock.unlock(); _ = dsClose(s); return }
            fd = s
            lock.unlock()
            backoff.reset()
            onLog?("console connected")
            serve(s)
            lock.lock(); fd = -1; lock.unlock()
            _ = dsClose(s)
            onLog?("console disconnected")
        }
    }

    private func serve(_ s: Int32) {
        guard dsWriteAll(s, connectSequence) else { return }
        var tv = timeval(tv_sec: 0, tv_usec: 500_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var reader = DSFrameReader()
        var buf = [UInt8](repeating: 0, count: 16384)
        var lastKeepalive = Date(), lastLiveness = Date(), lastRead = Date()
        while isRunning {
            let n = buf.withUnsafeMutableBytes { recv(s, $0.baseAddress, $0.count, 0) }
            if n == 0 { return }
            if n < 0, errno != EAGAIN, errno != EWOULDBLOCK, errno != EINTR { return }
            let now = Date()
            if n > 0 {
                lastRead = now
                for m in reader.append(buf[0..<n]) { if let msg = DSConsoleMessage.parse(m) { onMessage?(msg) } }
            }
            // The robot sends a keepalive every 2 s; silence for 6 s means the link is dead.
            if now.timeIntervalSince(lastRead) > 6 { return }
            if now.timeIntervalSince(lastKeepalive) >= 2 {
                guard dsWriteAll(s, DSConsoleFrame.keepalive) else { return }
                lastKeepalive = now
            }
            if now.timeIntervalSince(lastLiveness) >= 10 {
                guard dsWriteAll(s, DSConsoleFrame.frame(DSConsoleFrame.liveness, [0x02])) else { return }
                lastLiveness = now
            }
        }
    }
}

// MARK: POSIX helpers

#if canImport(Glibc)
private let dsSockDgram = Int32(SOCK_DGRAM.rawValue)
private let dsSockStream = Int32(SOCK_STREAM.rawValue)
private let dsClose = Glibc.close
private let dsConnect = Glibc.connect
private let dsBindCall = Glibc.bind
#else
private let dsSockDgram = SOCK_DGRAM
private let dsSockStream = SOCK_STREAM
private let dsClose = Darwin.close
private let dsConnect = Darwin.connect
private let dsBindCall = Darwin.bind
#endif

private func dsBind(_ fd: Int32, port: UInt16) -> Bool {
    var a = sockaddr_in()
    a.sin_family = sa_family_t(AF_INET)
    a.sin_port = port.bigEndian
    a.sin_addr.s_addr = 0 // INADDR_ANY
    return withUnsafePointer(to: &a) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { dsBindCall(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    } == 0
}

private func dsResolve(_ host: String, port: UInt16) -> sockaddr_in? {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = dsSockDgram
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &res) == 0, let r = res else { return nil }
    defer { freeaddrinfo(res) }
    return r.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
}

/// Connects with a timeout (non-blocking connect, then poll), returning a blocking socket.
private func dsConnectTCP(_ host: String, port: UInt16, timeoutSeconds: Int32) -> Int32? {
    guard var addr = dsResolve(host, port: port) else { return nil }
    let s = socket(AF_INET, dsSockStream, 0)
    guard s >= 0 else { return nil }
    var one: Int32 = 1
    setsockopt(s, Int32(IPPROTO_TCP), TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
    #if canImport(Darwin)
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    #endif
    let flags = fcntl(s, F_GETFL)
    _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
    let r = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { dsConnect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if r != 0 {
        guard errno == EINPROGRESS else { _ = dsClose(s); return nil }
        var p = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard poll(&p, 1, timeoutSeconds * 1000) == 1,
              getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 else { _ = dsClose(s); return nil }
    }
    _ = fcntl(s, F_SETFL, flags)
    return s
}

private func dsWriteAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var off = 0
    while off < bytes.count {
        let n = bytes[off...].withUnsafeBytes { buf -> Int in
            #if canImport(Glibc)
            return send(fd, buf.baseAddress, buf.count, Int32(MSG_NOSIGNAL))
            #else
            return send(fd, buf.baseAddress, buf.count, 0)
            #endif
        }
        if n <= 0 { return false }
        off += n
    }
    return true
}
