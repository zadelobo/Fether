import Foundation

/// Owns the NT4 connection and the 50 Hz publish loop for the four PhoneDrive topics.
public final class DriveSession: @unchecked Sendable {
    public enum Topic {
        public static let axes = "/PhoneDrive/axes"
        public static let buttons = "/PhoneDrive/buttons"
        public static let heartbeat = "/PhoneDrive/heartbeat"
        public static let source = "/PhoneDrive/source"
    }

    public static let publishPeriod: TimeInterval = 0.020

    public let client: NT4Client
    public let input: InputBox

    /// Called on the client queue.
    public var onStateChange: (@Sendable (ConnectionState) -> Void)? {
        get { client.onStateChange }
        set { client.onStateChange = newValue }
    }

    private let axesPub: NT4Client.Publisher
    private let buttonsPub: NT4Client.Publisher
    private let heartbeatPub: NT4Client.Publisher
    private let sourcePub: NT4Client.Publisher
    private var heartbeat: Int64 = 0
    private var latch = NeutralLatch()
    private var lastSource: InputSource?
    private var timer: DispatchSourceTimer?
    private var active = false

    public init(client: NT4Client, input: InputBox = InputBox()) {
        self.client = client
        self.input = input
        axesPub = client.addPublisher(name: Topic.axes, type: "double[]")
        buttonsPub = client.addPublisher(name: Topic.buttons, type: "boolean[]")
        heartbeatPub = client.addPublisher(name: Topic.heartbeat, type: "int")
        sourcePub = client.addPublisher(name: Topic.source, type: "string")
        client.onReady = { [weak self] in
            // New connection: start from zeros and resend the source string.
            self?.latch.arm()
            self?.lastSource = nil
        }
    }

    public convenience init(host: String, deviceName: String,
                            makeTransport: @escaping () -> NT4Transport = { URLSessionTransport() }) {
        let config = NT4Client.Configuration(host: host, clientName: "PhoneDrive-\(deviceName)")
        self.init(client: NT4Client(configuration: config, makeTransport: makeTransport))
    }

    /// The last heartbeat value sent (for tests and diagnostics).
    public var heartbeatValue: Int64 { client.sync { heartbeat } }

    /// Connects and starts publishing at 50 Hz.
    public func start() {
        client.queue.async { [self] in
            guard !active else { return }
            active = true
            latch.arm()
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: client.queue)
            t.schedule(deadline: .now() + Self.publishPeriod, repeating: Self.publishPeriod,
                       leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.publishTick() }
            t.resume()
            timer = t
        }
        client.start()
    }

    /// Publishes zeros once, stops publishing, and closes the socket shortly after
    /// so the zero frame can leave. Call when the app leaves the foreground.
    public func suspend(completion: (@Sendable () -> Void)? = nil) {
        client.queue.async { [self] in
            guard active else { completion?(); return }
            active = false
            timer?.cancel(); timer = nil
            let zeros = input.current.zeroed
            publish(zeros)
            client.queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                client.stop()
                client.queue.async { completion?() }
            }
        }
    }

    public func setHost(_ host: String) { client.setHost(host) }

    /// Holds output at zero until the input has been neutral once. Call when the
    /// input device changes (controller swapped, touch/gamepad switch) so a held
    /// stick or trigger on the new device cannot move the robot.
    public func requireNeutral() {
        client.queue.async { [self] in latch.arm() }
    }

    private func publishTick() {
        guard active else { return }
        let raw = input.current
        publish(latch.filter(raw))
    }

    private func publish(_ snapshot: InputSnapshot) {
        dispatchPrecondition(condition: .onQueue(client.queue))
        var values: [(pubuid: Int, value: NT4Value)] = [
            (axesPub.pubuid, .doubleArray(snapshot.axes)),
            (buttonsPub.pubuid, .booleanArray(snapshot.buttons)),
            (heartbeatPub.pubuid, .int(heartbeat + 1)),
        ]
        if lastSource != snapshot.source {
            values.append((sourcePub.pubuid, .string(snapshot.source.rawValue)))
        }
        if client.publishOnQueue(values) {
            heartbeat += 1
            lastSource = snapshot.source
        }
    }
}
