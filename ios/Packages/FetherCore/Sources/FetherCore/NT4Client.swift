import Foundation

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    /// Connected and clock-synced. `rttMillis` is the latest round-trip sample.
    case connected(rttMillis: Double?)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Publish-only NT4 client. Implements the parts of NT4 4.1 (with 4.0 fallback)
/// that a wireless input device needs: connect, time sync, publish, aliveness,
/// and reconnect with backoff.
///
/// All state lives on `queue`; public methods are safe to call from any thread.
public final class NT4Client: @unchecked Sendable {
    public struct Publisher: Sendable {
        public let pubuid: Int
        public let name: String
        public let type: String
    }

    public struct Configuration: Sendable {
        public var host: String
        public var port: Int = NT4Wire.port
        public var clientName: String
        /// WebSocket ping cadence and timeout (NT4 4.1 recommends 200 ms / 1 s).
        public var pingInterval: TimeInterval = 0.2
        public var pingTimeout: TimeInterval = 1.0
        /// RTT cadence and timeout; also the aliveness check on 4.0 connections.
        public var timeSyncInterval: TimeInterval = 1.0
        public var timeSyncTimeout: TimeInterval = 3.0
        /// Give up on a connection attempt that has not synced within this time.
        public var connectTimeout: TimeInterval = 3.0

        public init(host: String, port: Int = NT4Wire.port, clientName: String) {
            self.host = host
            self.port = port
            self.clientName = clientName
        }
    }

    public let queue = DispatchQueue(label: "Fether.NT4Client")
    private let queueKey = DispatchSpecificKey<Bool>()
    public private(set) var configuration: Configuration

    /// Called on `queue`.
    public var onStateChange: (@Sendable (ConnectionState) -> Void)?
    /// Called on `queue` each time a connection becomes usable (after first time sync).
    public var onReady: (@Sendable () -> Void)?
    /// Diagnostic log, called on `queue`.
    public var onLog: (@Sendable (String) -> Void)?
    /// Called on `queue` for each value the server sends on a subscribed topic.
    public var onValue: (@Sendable (_ topic: String, _ value: NT4Value) -> Void)?

    private let makeTransport: () -> NT4Transport
    private var transport: NT4Transport?
    private var generation = 0
    private var running = false
    private var publishers: [Publisher] = []
    private var nextPubuid = 1
    private var timeSync = TimeSync()
    private var backoff = Backoff()
    private var negotiatedV41 = false
    private var tick: DispatchSourceTimer?
    private var reconnectWork: DispatchWorkItem?
    private var connectStartedAt: Int64 = 0
    private var lastTimeSyncSent: Int64 = 0
    private var lastTimeSyncReply: Int64 = 0
    private var lastPingSent: Int64 = 0
    private var lastPong: Int64 = 0
    private var pingOutstanding = false
    private var opened = false
    private var announced: [String: NT4Wire.Announce] = [:]
    private var subscriptions: [(subuid: Int, topics: [String])] = []
    private var topicNamesByID: [Int64: String] = [:]

    public private(set) var state: ConnectionState = .disconnected {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public init(configuration: Configuration,
                makeTransport: @escaping () -> NT4Transport = { URLSessionTransport() }) {
        self.configuration = configuration
        self.makeTransport = makeTransport
        queue.setSpecific(key: queueKey, value: true)
    }

    /// Runs `body` on the client queue, inline if already on it (never deadlocks).
    public func sync<T>(_ body: () -> T) -> T {
        DispatchQueue.getSpecific(key: queueKey) == true ? body() : queue.sync(execute: body)
    }

    /// `ws://host:port/nt/<name>`, with `@` removed from the name as the spec asks.
    public static func url(host: String, port: Int, clientName: String) -> URL? {
        let cleaned = clientName.replacingOccurrences(of: "@", with: "-")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: allowed) ?? "Fether"
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "ws://\(hostPart):\(port)/nt/\(encoded)")
    }

    // MARK: Public API

    /// Registers a topic to publish on every connection. Call before `start()`.
    @discardableResult
    public func addPublisher(name: String, type: String) -> Publisher {
        sync {
            let p = Publisher(pubuid: nextPubuid, name: name, type: type)
            nextPubuid += 1
            publishers.append(p)
            return p
        }
    }

    /// Subscribes to topics on every connection (latest value only). Call before `start()`.
    public func addSubscription(topics: [String]) {
        sync { subscriptions.append((subuid: subscriptions.count + 1, topics: topics)) }
    }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            backoff.reset()
            startTick()
            connect()
        }
    }

    /// Closes the connection and stops reconnecting.
    public func stop() {
        queue.async { [self] in
            running = false
            reconnectWork?.cancel(); reconnectWork = nil
            tick?.cancel(); tick = nil
            teardown()
            state = .disconnected
        }
    }

    /// Changes the server address; reconnects if running.
    public func setHost(_ host: String, port: Int = NT4Wire.port) {
        queue.async { [self] in
            configuration.host = host
            configuration.port = port
            guard running else { return }
            teardown()
            backoff.reset()
            connect()
        }
    }

    /// True once the connection is up and the clock is synced; values sent before then are dropped.
    public var isReady: Bool { sync { transport != nil && timeSync.isSynced } }

    /// Sends one binary frame with all values, stamped with the current server time.
    /// Must be called on `queue` (use `publishAsync` otherwise). Returns false if not ready.
    @discardableResult
    public func publishOnQueue(_ values: [(pubuid: Int, value: NT4Value)]) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let transport, let ts = timeSync.serverTime(localMicros: MonotonicClock.nowMicros()) else {
            return false
        }
        var w = MessagePackWriter()
        for (pubuid, value) in values {
            NT4Wire.encodeValue(pubuid: Int64(pubuid), timestampMicros: max(ts, 2), value: value, into: &w)
        }
        transport.sendBinary(w.bytes)
        return true
    }

    public func publishAsync(_ values: [(pubuid: Int, value: NT4Value)]) {
        queue.async { [self] in _ = publishOnQueue(values) }
    }

    // MARK: Connection lifecycle

    private func connect() {
        guard running else { return }
        guard let url = Self.url(host: configuration.host, port: configuration.port,
                                 clientName: configuration.clientName) else {
            log("invalid address \(configuration.host)")
            scheduleReconnect()
            return
        }
        generation += 1
        let gen = generation
        timeSync.reset()
        announced.removeAll()
        topicNamesByID.removeAll()
        negotiatedV41 = false
        pingOutstanding = false
        opened = false
        connectStartedAt = MonotonicClock.nowMicros()
        state = .connecting
        let t = makeTransport()
        t.onEvent = { [weak self] event in
            guard let self else { return }
            self.queue.async {
                guard gen == self.generation else { return }
                self.handle(event)
            }
        }
        transport = t
        log("connecting to \(url.absoluteString)")
        t.connect(url: url, subprotocols: [NT4Wire.subprotocolV41, NT4Wire.subprotocolV40])
    }

    private func teardown() {
        generation += 1
        transport?.onEvent = nil
        transport?.close()
        transport = nil
        timeSync.reset()
    }

    private func connectionLost(_ reason: String?) {
        log("disconnected: \(reason ?? "unknown")")
        teardown()
        state = running ? .connecting : .disconnected
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard running else { return }
        reconnectWork?.cancel()
        let delay = backoff.nextDelay()
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handle(_ event: TransportEvent) {
        switch event {
        case let .opened(subprotocol):
            opened = true
            negotiatedV41 = subprotocol == NT4Wire.subprotocolV41
            log("open, subprotocol \(subprotocol ?? "none")")
            let now = MonotonicClock.nowMicros()
            lastPong = now
            lastTimeSyncReply = now
            // Measure RTT before any control traffic, per the spec.
            sendTimeSync()
        case let .binary(bytes):
            handleBinary(bytes)
        case let .text(text):
            for msg in NT4Wire.parseTextFrame(text) {
                switch msg {
                case let .announce(a): announced[a.name] = a; topicNamesByID[a.id] = a.name
                case let .unannounce(name, id): announced[name] = nil; topicNamesByID[id] = nil
                case .properties: break
                }
            }
        case let .closed(reason):
            connectionLost(reason)
        }
    }

    private func handleBinary(_ bytes: [UInt8]) {
        let messages: [NT4BinaryMessage]
        do {
            messages = try NT4Wire.decodeBinaryFrame(bytes)
        } catch {
            log("bad binary frame: \(error)")
            return
        }
        for m in messages where m.id == NT4Wire.rttID {
            guard let echoed = m.value.int64 else { continue }
            let now = MonotonicClock.nowMicros()
            let wasSynced = timeSync.isSynced
            timeSync.handleReply(echoedLocalMicros: echoed, serverMicros: m.timestampMicros, nowLocalMicros: now)
            lastTimeSyncReply = now
            if !wasSynced && timeSync.isSynced { becameReady() }
            if timeSync.isSynced {
                state = .connected(rttMillis: timeSync.lastRTTMicros.map { Double($0) / 1000 })
            }
        }
        for m in messages where m.id >= 0 {
            guard let name = topicNamesByID[m.id],
                  let value = NT4Value(typeCode: m.typeCode, payload: m.value) else { continue }
            onValue?(name, value)
        }
    }

    private func becameReady() {
        backoff.reset()
        let frame = NT4Wire.textFrame(
            publishers.map { NT4Wire.publish(name: $0.name, pubuid: $0.pubuid, type: $0.type) }
            + subscriptions.map { NT4Wire.subscribe(topics: $0.topics, subuid: $0.subuid,
                                                    options: ["topicsonly": false, "all": false]) })
        transport?.sendText(frame)
        log("synced, offset \(timeSync.offsetMicros ?? 0) us; published \(publishers.count) topics")
        onReady?()
    }

    private func sendTimeSync() {
        let now = MonotonicClock.nowMicros()
        lastTimeSyncSent = now
        transport?.sendBinary(NT4Wire.encodeTimeSyncRequest(localMicros: now))
    }

    // MARK: Housekeeping tick (pings, time sync, timeouts)

    private func startTick() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in self?.onTick() }
        t.resume()
        tick = t
    }

    private func onTick() {
        guard running, let transport else { return }
        let now = MonotonicClock.nowMicros()
        let cfg = configuration
        func micros(_ s: TimeInterval) -> Int64 { Int64(s * 1_000_000) }

        if !timeSync.isSynced {
            if now - connectStartedAt > micros(cfg.connectTimeout) {
                connectionLost("timed out connecting")
                return
            }
            // Retry the initial RTT request in case the first was sent before the socket settled.
            if opened && now - lastTimeSyncSent > micros(0.5) { sendTimeSync() }
            return
        }

        if now - lastTimeSyncSent >= micros(cfg.timeSyncInterval) { sendTimeSync() }
        if now - lastTimeSyncReply > micros(cfg.timeSyncTimeout) {
            connectionLost("no time sync reply for \(cfg.timeSyncTimeout) s")
            return
        }

        if negotiatedV41 && transport.supportsPing {
            if pingOutstanding && now - lastPingSent > micros(cfg.pingTimeout) {
                connectionLost("no pong for \(cfg.pingTimeout) s")
                return
            }
            if !pingOutstanding && now - lastPingSent >= micros(cfg.pingInterval) {
                pingOutstanding = true
                lastPingSent = now
                let gen = generation
                transport.sendPing { [weak self] error in
                    guard let self else { return }
                    self.queue.async {
                        guard gen == self.generation else { return }
                        if let error {
                            self.connectionLost("ping failed: \(error)")
                        } else {
                            self.pingOutstanding = false
                            self.lastPong = MonotonicClock.nowMicros()
                        }
                    }
                }
            }
        }
    }

    private func log(_ s: String) { onLog?(s) }

    /// Topics the server has announced on this connection (for diagnostics and tests).
    public var announcedTopics: [String: NT4Wire.Announce] { sync { announced } }
}
