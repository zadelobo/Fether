import SwiftUI
import UIKit
import PhoneDriveCore

struct HostPreset: Identifiable, Hashable {
    let name: String
    let host: String
    var id: String { host }

    static let all: [HostPreset] = [
        HostPreset(name: "Systemcore AP", host: "172.30.0.1"),
        HostPreset(name: "This device (iOS Simulator + WPILib sim)", host: "localhost"),
    ]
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

    /// Shown in NT viewers as `PhoneDrive-<driverName>`.
    var driverName: String {
        didSet {
            guard driverName != oldValue else { return }
            UserDefaults.standard.set(driverName, forKey: Keys.driverName)
            rebuildSession()
        }
    }

    // MARK: Layouts

    private(set) var layoutDoc: LayoutStore.Document
    private let store = LayoutStore(directory: LayoutStore.defaultDirectory())

    var layout: ControllerLayout {
        layoutDoc.layouts.first { $0.id == layoutDoc.selectedID } ?? layoutDoc.layouts[0]
    }

    // MARK: Input

    let gamepads = GamepadManager()
    /// Keep the touch controls even when a controller is connected.
    var preferTouch: Bool {
        didSet {
            UserDefaults.standard.set(preferTouch, forKey: Keys.preferTouch)
            pushInput()
        }
    }

    var usingGamepad: Bool { gamepads.active != nil && !preferTouch }

    /// Unit-circle stick positions, up positive, before dead zone.
    var leftStick: CGPoint = .zero { didSet { pushInput() } }
    var rightStick: CGPoint = .zero { didSet { pushInput() } }
    private(set) var pressedButtons: Set<Int> = []

    private var session: DriveSession?
    private var isActive = false
    /// Identifies the input device last used, to re-arm the zero latch when it changes.
    @ObservationIgnored private var lastDevice: String?
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    private enum Keys {
        static let host = "host"
        static let driverName = "driverName"
        static let preferTouch = "preferTouch"
    }

    init() {
        let defaults = UserDefaults.standard
        host = defaults.string(forKey: Keys.host) ?? HostPreset.all[0].host
        driverName = defaults.string(forKey: Keys.driverName) ?? "iPhone"
        preferTouch = defaults.bool(forKey: Keys.preferTouch)
        layoutDoc = store.load()
        gamepads.onInput = { [weak self] in self?.pushInput() }
    }

    // MARK: Lifecycle

    func activate() {
        guard !isActive else { return }
        isActive = true
        resetTouch()
        if session == nil { session = makeSession() }
        connectingSince = Date()
        session?.start()
        pushInput()
        haptics.prepare()
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        resetTouch()
        UIApplication.shared.isIdleTimerDisabled = false
        guard let session else { return }
        // Let the final zero frame leave even if iOS is suspending us.
        let task = BackgroundTask.begin()
        session.suspend { Task { @MainActor in task.end() } }
    }

    private func makeSession() -> DriveSession {
        let name = driverName.trimmingCharacters(in: .whitespaces)
        let s = DriveSession(host: host.trimmingCharacters(in: .whitespaces),
                             deviceName: name.isEmpty ? "iPhone" : name)
        s.onStateChange = { [weak self] state in
            Task { @MainActor in self?.apply(state) }
        }
        return s
    }

    private func rebuildSession() {
        let old = session
        session = nil
        old?.suspend()
        connection = .disconnected
        if isActive {
            session = makeSession()
            connectingSince = Date()
            session?.start()
        }
    }

    private func apply(_ state: ConnectionState) {
        connection = state
        switch state {
        case .connected:
            connectingSince = nil
        case .connecting:
            if connectingSince == nil { connectingSince = Date() }
        case .disconnected:
            connectingSince = nil
        }
        UIApplication.shared.isIdleTimerDisabled = isActive && state.isConnected
    }

    // MARK: Touch input

    func setButton(_ index: Int, pressed: Bool) {
        let changed = pressed ? pressedButtons.insert(index).inserted : pressedButtons.remove(index) != nil
        guard changed else { return }
        if pressed { haptics.impactOccurred() }
        pushInput()
    }

    func stickEngaged() { haptics.impactOccurred(intensity: 0.6) }

    private func resetTouch() {
        pressedButtons = []
        leftStick = .zero
        rightStick = .zero
    }

    /// Writes the current input to the publish loop. Called on every change.
    func pushInput() {
        guard let session else { return }
        let dz = layout.deadZone
        let gamepadSnapshot = usingGamepad ? gamepads.snapshot(deadZone: dz) : nil
        let device = gamepadSnapshot != nil ? "gamepad:\(String(describing: gamepads.active?.id))" : "touch"
        if device != lastDevice {
            lastDevice = device
            session.requireNeutral()
        }
        if let gamepadSnapshot {
            session.input.set(gamepadSnapshot)
            return
        }
        let l = StickMath.applyDeadZone(x: leftStick.x, y: leftStick.y, deadZone: dz)
        let r = StickMath.applyDeadZone(x: rightStick.x, y: rightStick.y, deadZone: dz)
        let lw = StickMath.toWPILib(x: l.x, up: l.y)
        let rw = StickMath.toWPILib(x: r.x, up: r.y)
        let buttons = layout.buttons.indices.map { pressedButtons.contains($0) }
        session.input.set(InputSnapshot(axes: [lw.x, lw.y, rw.x, rw.y], buttons: buttons, source: .touch))
    }

    // MARK: Layout editing

    func selectLayout(_ id: UUID) {
        layoutDoc.selectedID = id
        pressedButtons = []
        saveLayouts()
    }

    func updateLayout(_ layout: ControllerLayout) {
        var l = layout
        l.sanitize()
        guard let i = layoutDoc.layouts.firstIndex(where: { $0.id == l.id }) else { return }
        layoutDoc.layouts[i] = l
        pressedButtons = pressedButtons.filter { $0 < l.buttons.count }
        saveLayouts()
    }

    func addLayout() {
        let new = ControllerLayout(name: "Layout \(layoutDoc.layouts.count + 1)", columns: 4,
                                   buttons: (1...4).map { ButtonSpec(label: "\($0)") }, deadZone: 0.08)
        layoutDoc.layouts.append(new)
        layoutDoc.selectedID = new.id
        saveLayouts()
    }

    func deleteLayouts(at offsets: IndexSet) {
        guard layoutDoc.layouts.count - offsets.count >= 1 else { return }
        layoutDoc.layouts.remove(atOffsets: offsets)
        if !layoutDoc.layouts.contains(where: { $0.id == layoutDoc.selectedID }) {
            layoutDoc.selectedID = layoutDoc.layouts.first?.id
        }
        saveLayouts()
    }

    private func saveLayouts() {
        try? store.save(layoutDoc)
        pushInput()
    }
}

/// Wraps `beginBackgroundTask` so the identifier can be ended from a callback.
final class BackgroundTask: @unchecked Sendable {
    private var id: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    static func begin() -> BackgroundTask {
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "PhoneDrive.suspend") { [task] in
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
