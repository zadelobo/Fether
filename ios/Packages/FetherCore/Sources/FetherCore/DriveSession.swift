import Foundation

/// Owns the NT4 connection and the 50 Hz publish loop for the four Fether topics.
public final class DriveSession: @unchecked Sendable {
    public enum Topic {
        public static let axes = "/Fether/axes"
        public static let buttons = "/Fether/buttons"
        public static let pov = "/Fether/pov"
        public static let heartbeat = "/Fether/heartbeat"
        public static let source = "/Fether/source"
        public static let mode = "/Fether/mode"
        public static let enabled = "/Fether/enabled"
        public static let robotState = "/Fether/robot/state"
        public static let robotLog = "/Fether/robot/log"
        public static let robotBattery = "/Fether/robot/battery"
    }

    public static let publishPeriod: TimeInterval = 0.020

    public let client: NT4Client
    public let input: InputBox
    /// Enable / mode request, published every tick. Forced disabled on every (re)connect.
    public let control: ControlBox
    /// When set, also sends Driver Station control packets each tick, so the phone
    /// enables WPILib and the motors itself (replacing the official Driver Station).
    /// Enabled only goes out while this tick's NT4 publish succeeded.
    public let driverStation: DriverStationLink?

    /// What the robot says it is doing; called on the client queue.
    public var onRobotState: (@Sendable (RobotState?) -> Void)?
    /// New robot log lines (the robot republishes its whole ring); called on the client queue.
    public var onRobotLog: (@Sendable ([RobotLogLine]) -> Void)?
    /// Robot battery volts (robot libraries that publish it); called on the client queue.
    public var onRobotBattery: (@Sendable (Double) -> Void)?

    /// Called on the client queue.
    public var onStateChange: (@Sendable (ConnectionState) -> Void)? {
        get { client.onStateChange }
        set { client.onStateChange = newValue }
    }

    private let axesPub: NT4Client.Publisher
    private let buttonsPub: NT4Client.Publisher
    private let povPub: NT4Client.Publisher
    private let heartbeatPub: NT4Client.Publisher
    private let sourcePub: NT4Client.Publisher
    private let modePub: NT4Client.Publisher
    private let enabledPub: NT4Client.Publisher
    private var heartbeat: Int64 = 0
    private var latch = NeutralLatch()
    private var lastSource: InputSource?
    private var timer: DispatchSourceTimer?
    private var active = false

    public init(client: NT4Client, input: InputBox = InputBox(), control: ControlBox = ControlBox(),
                driverStation: DriverStationLink? = nil) {
        self.client = client
        self.input = input
        self.control = control
        self.driverStation = driverStation
        axesPub = client.addPublisher(name: Topic.axes, type: "double[]")
        buttonsPub = client.addPublisher(name: Topic.buttons, type: "boolean[]")
        heartbeatPub = client.addPublisher(name: Topic.heartbeat, type: "int")
        sourcePub = client.addPublisher(name: Topic.source, type: "string")
        modePub = client.addPublisher(name: Topic.mode, type: "string")
        enabledPub = client.addPublisher(name: Topic.enabled, type: "boolean")
        povPub = client.addPublisher(name: Topic.pov, type: "int")
        client.addSubscription(topics: [Topic.robotState, Topic.robotLog, Topic.robotBattery])
        client.onReady = { [weak self] in
            // New connection: start from zeros, disabled, and resend the source string.
            self?.latch.arm()
            self?.control.disable()
            self?.lastSource = nil
        }
        client.onValue = { [weak self] topic, value in
            guard let self else { return }
            switch (topic, value) {
            case (Topic.robotState, let .string(s)): self.onRobotState?(RobotState(rawValue: s))
            case (Topic.robotLog, let .stringArray(a)): self.onRobotLog?(RobotLogLine.parse(a))
            case (Topic.robotBattery, let .double(v)) where v.isFinite: self.onRobotBattery?(v)
            case (Topic.robotBattery, let .float(v)) where v.isFinite: self.onRobotBattery?(Double(v))
            default: break
            }
        }
    }

    public convenience init(host: String, deviceName: String, actAsDriverStation: Bool = false,
                            makeTransport: @escaping () -> NT4Transport = { URLSessionTransport() }) {
        let config = NT4Client.Configuration(host: host, clientName: "Fether-\(deviceName)")
        self.init(client: NT4Client(configuration: config, makeTransport: makeTransport),
                  driverStation: actAsDriverStation ? DriverStationLink(host: host) : nil)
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
            control.disable()
            let zeros = input.current.zeroed
            publish(zeros)
            driverStation?.stop(mode: control.current.mode)
            client.queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                client.stop()
                client.queue.async { completion?() }
            }
        }
    }

    public func setHost(_ host: String) {
        client.setHost(host)
        client.queue.async { [self] in driverStation?.setHost(host) }
    }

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
        let c = control.current // one read, so mode/enabled are consistent
        var values: [(pubuid: Int, value: NT4Value)] = [
            (axesPub.pubuid, .doubleArray(snapshot.axes)),
            (buttonsPub.pubuid, .booleanArray(snapshot.buttons)),
            (povPub.pubuid, .int(Int64(snapshot.pov))),
            (heartbeatPub.pubuid, .int(heartbeat + 1)),
            (modePub.pubuid, .string(c.mode.rawValue)),
            (enabledPub.pubuid, .boolean(c.enabled)),
        ]
        if lastSource != snapshot.source {
            values.append((sourcePub.pubuid, .string(snapshot.source.rawValue)))
        }
        let published = client.publishOnQueue(values)
        if published {
            heartbeat += 1
            lastSource = snapshot.source
        }
        driverStation?.send(enabled: c.enabled && published, mode: c.mode)
    }
}
