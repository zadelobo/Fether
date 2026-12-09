import Foundation
import GameController
import FetherCore

/// Tracks game controllers through Apple's GameController framework.
///
/// Wired (USB-C, or Lightning via adapter) and Bluetooth controllers arrive the
/// same way: iOS recognizes Xbox, DualSense, DualShock 4, Switch Pro and MFi
/// controllers over either link and exposes them as `GCExtendedGamepad`.
/// iOS gives apps no raw USB HID access, so controllers iOS does not recognize
/// (generic DirectInput/HID pads) never appear here.
///
/// With several controllers connected, the one iOS marks as current (the last
/// one touched) drives the robot.
@MainActor
@Observable
final class GamepadManager {
    struct ControllerInfo: Identifiable, Equatable {
        let id: ObjectIdentifier
        let name: String
        let category: String
        let supported: Bool
        let batteryLevel: Float?
        let charging: Bool
    }

    /// Robot button numbers (1-based) for the fixed gamepad mapping, matching
    /// WPILib's `XboxController` numbering for 1-10.
    static let buttonNames = ["A / Cross", "B / Circle", "X / Square", "Y / Triangle",
                              "Left bumper", "Right bumper", "View / Share", "Menu / Options",
                              "Left stick press", "Right stick press", "Left trigger", "Right trigger"]

    private(set) var controllers: [ControllerInfo] = []
    /// The controller in use, or nil when none with an extended profile is connected.
    private(set) var active: ControllerInfo?

    @ObservationIgnored var onInput: (() -> Void)?
    @ObservationIgnored private var current: GCController?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect,
                     .GCControllerDidDisconnect,
                     .GCControllerDidBecomeCurrent,
                     .GCControllerDidStopBeingCurrent] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    /// Re-reads the controller list and re-binds input handlers.
    func refresh() {
        let all = GCController.controllers()
        controllers = all.map(Self.info)

        // Prefer iOS's current controller; fall back to the newest supported one.
        let chosen = [GCController.current].compactMap { $0 }.filter { $0.extendedGamepad != nil }.first
            ?? all.last { $0.extendedGamepad != nil }

        if chosen !== current {
            current?.extendedGamepad?.valueChangedHandler = nil
            current = chosen
            chosen?.handlerQueue = .main
            chosen?.extendedGamepad?.valueChangedHandler = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.onInput?() }
            }
            chosen?.playerIndex = .index1
        }
        active = current.map(Self.info)
        // Push immediately: a controller that just disconnected must zero the robot now.
        onInput?()
    }

    /// Current controller state as robot input, or nil if no supported controller.
    func snapshot(deadZone: Double) -> InputSnapshot? {
        guard let g = current?.extendedGamepad else { return nil }
        let l = StickMath.applyDeadZone(x: Double(g.leftThumbstick.xAxis.value),
                                        y: Double(g.leftThumbstick.yAxis.value), deadZone: deadZone)
        let r = StickMath.applyDeadZone(x: Double(g.rightThumbstick.xAxis.value),
                                        y: Double(g.rightThumbstick.yAxis.value), deadZone: deadZone)
        let lw = StickMath.toWPILib(x: l.x, up: l.y)
        let rw = StickMath.toWPILib(x: r.x, up: r.y)
        let buttons: [Bool] = [
            g.buttonA.isPressed,
            g.buttonB.isPressed,
            g.buttonX.isPressed,
            g.buttonY.isPressed,
            g.leftShoulder.isPressed,
            g.rightShoulder.isPressed,
            g.buttonOptions?.isPressed ?? false,
            g.buttonMenu.isPressed,
            g.leftThumbstickButton?.isPressed ?? false,
            g.rightThumbstickButton?.isPressed ?? false,
            g.leftTrigger.value > 0.5,
            g.rightTrigger.value > 0.5,
        ]
        let pov = InputSnapshot.povAngle(up: g.dpad.up.isPressed, right: g.dpad.right.isPressed,
                                         down: g.dpad.down.isPressed, left: g.dpad.left.isPressed)
        return InputSnapshot(axes: [lw.x, lw.y, rw.x, rw.y], buttons: buttons, pov: pov, source: .gamepad)
    }

    private static func info(_ c: GCController) -> ControllerInfo {
        let battery = c.battery
        return ControllerInfo(
            id: ObjectIdentifier(c),
            name: c.vendorName ?? "Controller",
            category: c.productCategory,
            supported: c.extendedGamepad != nil,
            batteryLevel: battery.map { $0.batteryLevel },
            charging: battery?.batteryState == .charging || battery?.batteryState == .full)
    }
}
