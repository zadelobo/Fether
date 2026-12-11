import Foundation

public enum InputSource: String, Codable, Sendable {
    case touch
    case gamepad
}

/// One frame of driver input, already in WPILib conventions:
/// axes are -1...1 with Y negative when the stick is pushed forward/up,
/// matching `XboxController.getLeftY()`.
public struct InputSnapshot: Equatable, Sendable {
    public static let axisCount = 4
    public static let maxButtons = 12

    /// `[leftX, leftY, rightX, rightY]`
    public var axes: [Double]
    /// In layout order; at most `maxButtons`.
    public var buttons: [Bool]
    /// D-pad as a WPILib POV angle: 0 up, 90 right, 180 down, 270 left, diagonals between; -1 released.
    public var pov: Int
    public var source: InputSource
    /// `[left, right]` trigger, 0...1. Defaults to the L2/R2 buttons (indexes 10 and 11) as 0 or 1,
    /// which is all the touch pad has; game controllers pass their analog values.
    public var triggers: [Double]

    public init(axes: [Double] = [0, 0, 0, 0], buttons: [Bool] = [], pov: Int = -1,
                source: InputSource = .touch, triggers: [Double]? = nil) {
        self.axes = axes
        self.buttons = buttons
        self.pov = pov
        self.source = source
        self.triggers = triggers ?? [10, 11].map { $0 < buttons.count && buttons[$0] ? 1 : 0 }
        normalize()
    }

    /// POV angle for held D-pad directions. Opposite directions cancel (like a real D-pad).
    public static func povAngle(up: Bool, right: Bool, down: Bool, left: Bool) -> Int {
        let v = (up == down) ? 0 : (up ? 1 : -1)   // +1 up
        let h = (left == right) ? 0 : (right ? 1 : -1) // +1 right
        switch (h, v) {
        case (0, 1): return 0
        case (1, 1): return 45
        case (1, 0): return 90
        case (1, -1): return 135
        case (0, -1): return 180
        case (-1, -1): return 225
        case (-1, 0): return 270
        case (-1, 1): return 315
        default: return -1
        }
    }

    public static func zero(buttonCount: Int, source: InputSource) -> InputSnapshot {
        InputSnapshot(axes: [0, 0, 0, 0], buttons: Array(repeating: false, count: buttonCount),
                      pov: -1, source: source)
    }

    /// Clamps axes, fixes the axis count, caps the button count. Non-finite values become 0.
    public mutating func normalize() {
        var a = Array(axes.prefix(Self.axisCount))
        while a.count < Self.axisCount { a.append(0) }
        axes = a.map { $0.isFinite ? min(1, max(-1, $0)) : 0 }
        if pov < 0 || pov > 315 || pov % 45 != 0 { pov = -1 }
        if buttons.count > Self.maxButtons { buttons = Array(buttons.prefix(Self.maxButtons)) }
        var t = Array(triggers.prefix(2))
        while t.count < 2 { t.append(0) }
        triggers = t.map { $0.isFinite ? min(1, max(0, $0)) : 0 }
    }

    public var isNeutral: Bool {
        axes.allSatisfy { $0 == 0 } && !buttons.contains(true) && pov == -1 && triggers.allSatisfy { $0 == 0 }
    }

    public var zeroed: InputSnapshot { .zero(buttonCount: buttons.count, source: source) }
}

public enum StickMath {
    /// Radial dead zone with rescale, so output starts at 0 at the dead-zone edge
    /// and reaches 1 at full deflection. Input and output are clamped to the unit circle.
    public static func applyDeadZone(x: Double, y: Double, deadZone: Double) -> (x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return (0, 0) }
        let dz = min(max(deadZone, 0), 0.95)
        let mag = (x * x + y * y).squareRoot()
        guard mag > dz, mag > 0 else { return (0, 0) }
        let clamped = min(mag, 1)
        let scaled = (clamped - dz) / (1 - dz)
        return (x / mag * scaled, y / mag * scaled)
    }

    /// Converts a stick reading where up is positive (screen-up for touch,
    /// GameController's convention for gamepads) to WPILib's up-is-negative Y.
    public static func toWPILib(x: Double, up: Double) -> (x: Double, y: Double) {
        (x, up == 0 ? 0 : -up)
    }
}

/// After every (re)connect, hold output at zero until the driver's input has
/// been neutral at least once, so a held stick or button never carries over.
public struct NeutralLatch: Sendable {
    public private(set) var holding = true

    public init() {}

    public mutating func arm() { holding = true }

    public mutating func filter(_ input: InputSnapshot) -> InputSnapshot {
        if holding {
            if input.isNeutral { holding = false }
            return input.zeroed
        }
        return input
    }
}

/// Thread-safe holder the UI writes to and the publish loop reads from.
public final class InputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: InputSnapshot

    public init(_ initial: InputSnapshot = .zero(buttonCount: 0, source: .touch)) { value = initial }

    public var current: InputSnapshot {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    public func set(_ v: InputSnapshot) {
        var v = v
        v.normalize()
        lock.lock(); value = v; lock.unlock()
    }
}
