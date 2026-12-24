import SwiftUI
import UIKit
import FetherCore

struct HostPreset: Identifiable, Hashable {
    let name: String
    let host: String
    var id: String { host }

    static let all: [HostPreset] = [
        HostPreset(name: "Systemcore AP", host: "172.30.0.1"),
    ]
}

/// Which program the robot belongs to; decides how the radio address is derived.
enum Program: String, CaseIterable, Identifiable {
    case frc = "FRC", ftc = "FTC"
    var id: String { rawValue }

    /// Largest team number the program uses (FRC packs it into 10.TE.AM.2).
    static let maxFRCTeam = 25599

    /// Largest team number the program uses; the adoption counter accepts exactly this range.
    var maxTeam: Int { self == .frc ? Self.maxFRCTeam : 99999 }

    /// The team number as an integer, or nil while the field is blank or out of range.
    func validTeam(_ team: String) -> Int? {
        guard let n = Int(team), (1...maxTeam).contains(n) else { return nil }
        return n
    }

    /// The robot's address on the program's radio, or nil while the team number isn't usable.
    /// FRC: team 1234 is 10.12.34.2. FTC: a Control Hub is always 192.168.43.1 over Wi-Fi Direct.
    func radioHost(team: String) -> String? {
        switch self {
        case .ftc:
            return "192.168.43.1"
        case .frc:
            guard let n = Int(team), (1...Self.maxFRCTeam).contains(n) else { return nil }
            return "10.\(n / 100).\(n % 100).2"
        }
    }
}

/// The safety state the whole UI is tinted by.
enum Glow: Equatable {
    /// No link to the robot.
    case offline, connecting
    /// Linked; robot not enabled.
    case disabled
    /// Enable requested; the robot has not confirmed it yet.
    case pending
    /// Robot reports it is running the requested mode.
    case enabled

    var color: Color {
        switch self {
        case .offline, .connecting: return Theme.blue
        case .disabled: return Theme.scarlet
        case .pending: return Theme.amber
        case .enabled: return Theme.green
        }
    }

    var title: String {
        switch self {
        case .offline: return "Offline"
        case .connecting: return "Connecting"
        case .disabled: return "Disabled"
        case .pending: return "Enabling"
        case .enabled: return "Enabled"
        }
    }

    var mark: StationState {
        switch self {
        case .offline: return .fault
        case .connecting, .pending: return .waiting
        case .disabled: return .idle
        case .enabled: return .holds
        }
    }
}

@MainActor
@Observable
final class AppModel {
    // MARK: Connection

    private(set) var connection: ConnectionState = .disconnected
    /// When the current run of failed attempts started; drives the local-network hint.
    private(set) var connectingSince: Date?

    var host: String {
        didSet {
            guard host != oldValue else { return }
            UserDefaults.standard.set(host, forKey: Keys.host)
            session?.setHost(host.trimmingCharacters(in: .whitespaces))
        }
    }

    var program: Program {
        didSet {
            guard program != oldValue else { return }
            UserDefaults.standard.set(program.rawValue, forKey: Keys.program)
            adoptRadioHost()
            scheduleAdoptionReport(after: .seconds(10))
        }
    }

    /// Digits only, as typed.
    var teamNumber: String {
        didSet {
            guard teamNumber != oldValue else { return }
            UserDefaults.standard.set(teamNumber, forKey: Keys.teamNumber)
            adoptRadioHost()
            scheduleAdoptionReport(after: .seconds(10))
        }
    }

    /// The address the radio gives the robot, once Team Info is filled in.
    var radioHost: String? { program.radioHost(team: teamNumber) }

    @ObservationIgnored private var adoptionTask: Task<Void, Never>?

    /// Reports Team Info once it has sat unchanged for `delay`, so a half-typed number is never sent.
    private func scheduleAdoptionReport(after delay: Duration) {
        adoptionTask?.cancel()
        guard countTeam else { return }
        adoptionTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.countTeam else { return }
            await AdoptionReporter.reportIfNeeded(program: program, team: teamNumber)
        }
    }

    /// Team Info fills in the address; the Systemcore AP row or a custom address can still override it.
    private func adoptRadioHost() {
        if let radioHost { host = radioHost }
    }

    /// Robot code sees this phone as a controller named `Fether-<driverName>`.
    var driverName: String {
        didSet {
            guard driverName != oldValue else { return }
            UserDefaults.standard.set(driverName, forKey: Keys.driverName)
            rebuildSession()
        }
    }

    // MARK: Robot control

    /// Requested mode. Changing it while enabled disables first; the driver re-enables on purpose.
    var mode: DriveMode = .teleop {
        didSet {
            guard mode != oldValue else { return }
            if enabled {
                enabled = false
                disableHaptic()
                logApp(.info, "Disabled: mode changed to \(mode.title)")
            }
            pushControl()
        }
    }
    /// What the phone is asking for. Never true while disconnected.
    private(set) var enabled = false
    /// What the robot reports it is honoring (from its Driver Station replies); nil until it replies.
    private(set) var robotState: RobotState?
    /// False when the robot replies but no robot program is running.
    private(set) var robotCodeRunning = true
    /// Robot battery in volts, from the robot's replies; nil until it reports one.
    private(set) var robotBattery: Double?
    /// True once the driver has enabled in this app session; hides the gesture caption.
    private(set) var enabledThisSession = false

    var canEnable: Bool { connection.isConnected }

    var glow: Glow {
        if let preview = DebugPreview.glow { return preview }
        switch connection {
        case .disconnected: return .offline
        case .connecting: return .connecting
        case .connected:
            guard enabled else { return .disabled }
            let honoring: Bool
            switch robotState {
            case .teleop: honoring = mode == .teleop
            case .auto: honoring = mode == .auto
            default: honoring = false
            }
            return honoring ? .enabled : .pending
        }
    }

    func setEnabled(_ on: Bool) {
        if on {
            guard canEnable, !enabled else { return }
            enabled = true
            enabledThisSession = true
            enableHaptic()
            logApp(.info, "Enable requested (\(mode.title))")
        } else {
            guard enabled else { return }
            enabled = false
            disableHaptic()
            logApp(.info, "Disable requested")
        }
        pushControl()
    }

    private func pushControl() {
        session?.control.set(ControlState(mode: mode, enabled: enabled))
    }

    // MARK: Enable gesture

    /// 0...1 while a three-finger enable swipe is in progress, else nil.
    private(set) var enableProgress: Double?
    @ObservationIgnored private var lastTick = 0

    /// Three fingers landed. Disabling happens on contact, before anything else.
    func threeFingerDown() {
        suppressTouch = true
        if enabled {
            setEnabled(false)
            logApp(.info, "Disabled by three-finger touch")
        } else if canEnable {
            enableProgress = 0
            lastTick = 0
        } else {
            refusal.notificationOccurred(.warning)
        }
    }

    func threeFingerMoved(progress: Double) {
        guard enableProgress != nil else { return }
        let p = min(max(progress, 0), 1)
        enableProgress = p
        let tick = Int(p * 8)
        if tick > lastTick, hapticsOn { selection.selectionChanged() }
        lastTick = max(lastTick, tick)
        if p >= 1 {
            enableProgress = nil
            setEnabled(true)
        }
    }

    /// All three fingers lifted.
    func threeFingerEnded() {
        enableProgress = nil
        suppressTouch = false
        resetTouch()
    }

    // MARK: Settings

    var deadZone: Double {
        didSet { UserDefaults.standard.set(deadZone, forKey: Keys.deadZone); pushInput() }
    }
    /// Control-press haptics. Enable and disable always buzz.
    var hapticsOn: Bool {
        didSet { UserDefaults.standard.set(hapticsOn, forKey: Keys.haptics) }
    }

    /// Whether Team Info may be sent to the adoption counter. On by default; Settings turns it off.
    var countTeam: Bool {
        didSet {
            UserDefaults.standard.set(countTeam, forKey: Keys.countTeam)
            if countTeam { scheduleAdoptionReport(after: .seconds(3)) } else { adoptionTask?.cancel() }
        }
    }
    var coachSeen: Bool {
        didSet { UserDefaults.standard.set(coachSeen, forKey: Keys.coachSeen) }
    }
    /// First-launch setup (team number, then the controller) is finished or skipped.
    var onboarded: Bool {
        didSet { UserDefaults.standard.set(onboarded, forKey: Keys.onboarded) }
    }
    /// Where the first-launch tour is, once the team step is done; nil outside onboarding.
    var tour: TourStep?

    /// Set when onboarding ends, so the panel opens on Drive rather than the tab the tour stopped on.
    var panelStartsOnDrive = false

    func finishOnboarding() {
        tour = nil
        onboarded = true
        panelStartsOnDrive = true
    }

    /// Presented from ContentView so the panel and the controller share one sheet and one alert.
    var showTroubleshooting = false
    var confirmRestartOnboarding = false
    /// The Wi-Fi warning being explained, held still while the sheet is up even as the network is re-read.
    var wifiExplaining: WiFiMonitor.Warning?
    /// Why the Wi-Fi name is hidden, while its centered pop-up is up.
    var wifiNameExplaining: WiFiMonitor.Warning?

    /// Replays the first-launch tour from the team step; settings are kept.
    func restartOnboarding() {
        tour = nil
        coachSeen = false
        onboarded = false
    }

    // MARK: Log

    private(set) var log = LogBook()

    func logApp(_ level: LogLevel, _ text: String) { log.appendApp(level, text) }
    func clearLog() { log.clear() }

    // MARK: Input

    let gamepads = GamepadManager()
    let wifi = WiFiMonitor()

    /// Why the phone's Wi-Fi doesn't look like the robot's network, or nil when it does or there's nothing to check.
    var wifiWarning: WiFiMonitor.Warning? {
        WiFiMonitor.warning(for: wifi.reading, host: host, program: program, team: teamNumber,
                            driven: wifi.drivenNetworks)
    }

    private var wifiSearch: WiFiMonitor.Search { .init(program: program, team: teamNumber) }

    func applyWiFiFix(_ fix: WiFiMonitor.Fix) {
        switch fix {
        case let .join(networks):
            wifi.join(networks, search: wifiSearch)
        case let .enterPassword(ssid):
            wifi.join([ssid], askAgain: true, search: wifiSearch)
        case let .find(search):
            wifi.find(search)
        case .showName:
            wifi.tap()
        case .useSystemcore:
            host = HostPreset.all[0].host
        case let .useRadio(p):
            program = p
            if let radioHost { host = radioHost }
        }
    }

    /// A connected controller always drives; touch comes back when it disconnects.
    var usingGamepad: Bool { gamepads.active != nil }

    /// The touch pad is on screen (landscape). Off in portrait, where touch sends neutral.
    var touchVisible = false {
        didSet {
            guard touchVisible != oldValue else { return }
            resetTouch()
            pushInput()
        }
    }

    /// Touch pad state, as drawn and sent.
    private(set) var touch = PadState()
    /// Ignore touch input while a three-finger gesture is on the glass.
    @ObservationIgnored private var suppressTouch = false

    private var session: DriverStationSession?
    private var isActive = false
    /// Tells the session the main thread is alive. Touches, controllers and Disable all arrive on
    /// it, so if it freezes the session has to disable the robot by itself.
    @ObservationIgnored private var heartbeat: Timer?
    /// Identifies the input device last used, to re-arm the zero latch when it changes.
    @ObservationIgnored private var lastDevice: String?
    @ObservationIgnored private let tap = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private let soft = UIImpactFeedbackGenerator(style: .soft)
    @ObservationIgnored private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    @ObservationIgnored private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    @ObservationIgnored private let selection = UISelectionFeedbackGenerator()
    @ObservationIgnored private let refusal = UINotificationFeedbackGenerator()

    private enum Keys {
        static let host = "host"
        static let program = "program"
        static let teamNumber = "teamNumber"
        static let driverName = "driverName"
        static let deadZone = "deadZone"
        static let haptics = "haptics"
        static let countTeam = "countTeam"
        static let coachSeen = "coachSeen"
        static let onboarded = "onboarded"
        /// Removed setting ("Act as Driver Station"); deleted from old installs.
        static let removedActAsDS = "actAsDriverStation"
    }

    init() {
        let defaults = UserDefaults.standard
        host = defaults.string(forKey: Keys.host) ?? HostPreset.all[0].host
        program = defaults.string(forKey: Keys.program).flatMap(Program.init(rawValue:)) ?? .frc
        teamNumber = defaults.string(forKey: Keys.teamNumber) ?? ""
        driverName = defaults.string(forKey: Keys.driverName) ?? String(UIDevice.current.name.prefix(24))
        deadZone = defaults.object(forKey: Keys.deadZone) as? Double ?? 0.08
        hapticsOn = defaults.object(forKey: Keys.haptics) as? Bool ?? true
        countTeam = defaults.object(forKey: Keys.countTeam) as? Bool ?? true
        coachSeen = defaults.bool(forKey: Keys.coachSeen)
        // Installs from before onboarding existed have already set the app up; don't walk them through it.
        onboarded = defaults.object(forKey: Keys.onboarded) as? Bool
            ?? [Keys.host, Keys.teamNumber, Keys.coachSeen].contains { defaults.object(forKey: $0) != nil }
        if DebugPreview.onboarding {
            onboarded = false
            coachSeen = false
        } else if let step = DebugPreview.tour {
            onboarded = false
            coachSeen = false
            tour = step
        } else if DebugPreview.coach {
            onboarded = true
            coachSeen = false
        }
        defaults.removeObject(forKey: Keys.removedActAsDS)
        gamepads.onInput = { [weak self] in self?.pushInput() }
        wifi.log = { [weak self] in self?.logApp($0, $1) }
    }

    // MARK: Haptics

    /// Rising double tap: soft, then rigid.
    private func enableHaptic() {
        soft.impactOccurred(intensity: 0.6)
        Task { @MainActor [rigid] in
            try? await Task.sleep(for: .milliseconds(110))
            rigid.impactOccurred(intensity: 1)
        }
    }

    /// One heavy thud.
    private func disableHaptic() { heavy.impactOccurred(intensity: 1) }

    // MARK: Lifecycle

    func activate() {
        guard !isActive else { return }
        isActive = true
        scheduleAdoptionReport(after: .seconds(3))
        resetTouch()
        if session == nil { session = makeSession() }
        pushControl()
        connectingSince = Date()
        session?.start()
        startHeartbeat()
        pushInput()
        for g in [tap, soft, rigid, heavy] { g.prepare() }
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        heartbeat?.invalidate()
        heartbeat = nil
        resetTouch()
        enabled = false // the session also forces this on the wire; keep the UI in step
        enableProgress = nil
        logApp(.info, "App left the foreground: disabled")
        UIApplication.shared.isIdleTimerDisabled = false
        guard let session else { return }
        // Let the final zero frame leave even if iOS is suspending us.
        let task = BackgroundTask.begin()
        session.suspend { Task { @MainActor in task.end() } }
    }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        let t = Timer(timeInterval: DriverStationSession.appHeartbeatTimeout / 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.session?.heartbeat() }
        }
        // Common modes: the default mode alone stops while a list scrolls.
        RunLoop.main.add(t, forMode: .common)
        heartbeat = t
    }

    private func makeSession() -> DriverStationSession {
        let name = driverName.trimmingCharacters(in: .whitespaces)
        var descriptor = FetherGamepad.descriptor
        descriptor.name = "Fether-\(name.isEmpty ? "iPhone" : name)"
        let s = DriverStationSession(host: host.trimmingCharacters(in: .whitespaces), descriptors: [descriptor],
                                     heartbeatTimeout: DriverStationSession.appHeartbeatTimeout)
        s.onStateChange = { [weak self] state in
            Task { @MainActor in self?.apply(state) }
        }
        s.onForcedDisable = { [weak self] reason in
            Task { @MainActor in self?.forcedDisable(reason) }
        }
        // Replies arrive at 50 Hz; hop to the main actor only when what is shown changes.
        let shown = StatusFilter()
        s.onStatus = { [weak self] status in
            let battery = status.batteryVolts.map { ($0 * 10).rounded() / 10 }
            guard shown.changed(status.robotState, status.codeRunning, battery) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.robotState = status.robotState
                self.robotCodeRunning = status.codeRunning
                self.robotBattery = battery
                if DebugPreview.glow == nil, self.glow == .enabled { self.wifi.rememberDriven() }
            }
        }
        s.onConsole = { [weak self] level, text in
            Task { @MainActor in self?.log.appendRobot(level, text) }
        }
        return s
    }

    /// The session has already disabled. Drop the request here too, or the UI waits on "Enabling"
    /// for a robot that was never asked again. Pushing it also cancels an Enable that raced this.
    private func forcedDisable(_ reason: DriverStationSession.ForcedDisable) {
        if enabled { enabled = false; disableHaptic() }
        enableProgress = nil
        pushControl()
        switch reason {
        case .robotCodeStopped: logApp(.warn, "Robot code stopped: disabled")
        case .appStalled: logApp(.warn, "Fether stopped responding for a moment: disabled")
        }
    }

    private func rebuildSession() {
        let old = session
        session = nil
        old?.suspend()
        connection = .disconnected
        if enabled { enabled = false; disableHaptic() }
        robotState = nil
        robotCodeRunning = true
        robotBattery = nil
        if isActive {
            session = makeSession()
            connectingSince = Date()
            session?.start()
        }
    }

    private func apply(_ state: ConnectionState) {
        let wasConnected = connection.isConnected
        connection = state
        switch state {
        case .connected:
            connectingSince = nil
            if !wasConnected {
                // The session disables on every (re)connect; mirror that in the UI.
                enabled = false
                robotState = nil
                logApp(.info, "Connected to \(host)")
                pushControl()
            }
        case .connecting:
            if connectingSince == nil { connectingSince = Date() }
        case .disconnected:
            connectingSince = nil
        }
        if !state.isConnected && wasConnected {
            robotState = nil
            robotCodeRunning = true
            robotBattery = nil
            enableProgress = nil
            if enabled { enabled = false; disableHaptic() }
            logApp(.warn, "Disconnected: disabled")
        }
        UIApplication.shared.isIdleTimerDisabled = isActive && state.isConnected
    }

    // MARK: Touch input

    func setButton(_ button: PadButton, pressed: Bool) {
        guard !suppressTouch || !pressed, touch.buttons[button.rawValue] != pressed else { return }
        if pressed { pressHaptic() }
        touch.buttons[button.rawValue] = pressed
        pushInput()
    }

    func setDPad(_ direction: DPadDirection, pressed: Bool) {
        guard !suppressTouch || !pressed, touch.dpad.contains(direction) != pressed else { return }
        if pressed { pressHaptic() }
        if pressed { touch.dpad.insert(direction) } else { touch.dpad.remove(direction) }
        pushInput()
    }

    /// Unit-circle stick position, up positive. `left` picks the stick.
    func setStick(left: Bool, _ value: CGPoint) {
        let v = suppressTouch ? .zero : value
        if left { guard touch.left != v else { return }; touch.left = v }
        else { guard touch.right != v else { return }; touch.right = v }
        pushInput()
    }

    func stickEngaged() {
        guard hapticsOn else { return }
        tap.impactOccurred(intensity: 0.6)
        tap.prepare()
    }

    /// Fires before any state or network work so the tap lands with the touch. The engine
    /// idles a few seconds after `prepare()`, and a cold engine adds tens of milliseconds,
    /// so every tap re-arms it for the next one.
    private func pressHaptic() {
        guard hapticsOn else { return }
        tap.impactOccurred()
        tap.prepare()
    }

    private func resetTouch() {
        touch = PadState()
    }

    /// Writes the current input to the publish loop. Called on every change.
    func pushInput() {
        guard let session else { return }
        let gamepadSnapshot = usingGamepad ? gamepads.snapshot(deadZone: deadZone) : nil
        let device = gamepadSnapshot != nil ? "gamepad:\(String(describing: gamepads.active?.id))" : "touch"
        if device != lastDevice {
            lastDevice = device
            session.requireNeutral()
        }
        if let gamepadSnapshot {
            session.input.set(gamepadSnapshot)
            return
        }
        guard touchVisible, !suppressTouch else {
            session.input.set(.zero(buttonCount: PadButton.count, source: .touch))
            return
        }
        let l = StickMath.applyDeadZone(x: touch.left.x, y: touch.left.y, deadZone: deadZone)
        let r = StickMath.applyDeadZone(x: touch.right.x, y: touch.right.y, deadZone: deadZone)
        let lw = StickMath.toWPILib(x: l.x, up: l.y)
        let rw = StickMath.toWPILib(x: r.x, up: r.y)
        let d = touch.dpad
        let pov = InputSnapshot.povAngle(up: d.contains(.up), right: d.contains(.right),
                                         down: d.contains(.down), left: d.contains(.left))
        session.input.set(InputSnapshot(axes: [lw.x, lw.y, rw.x, rw.y], buttons: touch.buttons, pov: pov,
                                        source: .touch))
    }
}

/// Remembers the last robot status shown, on the session queue.
private final class StatusFilter: @unchecked Sendable {
    private var last: (RobotState, Bool, Double?)?

    func changed(_ state: RobotState, _ code: Bool, _ battery: Double?) -> Bool {
        if let l = last, l.0 == state, l.1 == code, l.2 == battery { return false }
        last = (state, code, battery)
        return true
    }
}

/// Wraps `beginBackgroundTask` so the identifier can be ended from a callback.
final class BackgroundTask: @unchecked Sendable {
    private var id: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    static func begin() -> BackgroundTask {
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "Fether.suspend") { [task] in
            // The expiration handler runs on the main thread.
            MainActor.assumeIsolated { task.end() }
        }
        return task
    }

    @MainActor
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
