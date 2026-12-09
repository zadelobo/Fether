import Foundation

/// What the phone asks the robot to run. Mirrors the robot library's `getMode()`.
public enum DriveMode: String, CaseIterable, Codable, Sendable {
    case teleop
    case auto

    public var title: String { self == .teleop ? "Teleop" : "Auto" }
}

/// Enable / mode request published to the robot every tick.
public struct ControlState: Equatable, Sendable {
    public var mode: DriveMode
    public var enabled: Bool

    public init(mode: DriveMode = .teleop, enabled: Bool = false) {
        self.mode = mode
        self.enabled = enabled
    }
}

/// Thread-safe holder the UI writes to and the publish loop reads from.
public final class ControlBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: ControlState

    public init(_ initial: ControlState = ControlState()) { value = initial }

    public var current: ControlState {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    public func set(_ v: ControlState) {
        lock.lock(); value = v; lock.unlock()
    }

    /// Forces enabled off, keeping mode. Used on every (re)connect and on suspend,
    /// so a robot is never left enabled by a phone that is not talking to it.
    public func disable() {
        lock.lock(); value.enabled = false; lock.unlock()
    }
}
