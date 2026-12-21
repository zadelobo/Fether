import Foundation

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    /// Datagrams come back from the host, but every one is of a protocol generation Fether does
    /// not speak (see `DSStatus.classify`). Never connected, never enabled; real silence stays
    /// `.connecting`.
    case protocolMismatch
    /// The robot is answering. `rttMillis` is the latest round-trip sample.
    case connected(rttMillis: Double?)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Monotonic local clock in microseconds.
public enum MonotonicClock {
    public static func nowMicros() -> Int64 {
        Int64(DispatchTime.now().uptimeNanoseconds / 1_000)
    }
}

/// Reconnect delay: doubles from `initial` up to `maximum`.
public struct Backoff: Sendable {
    public var initial: TimeInterval = 0.25
    public var maximum: TimeInterval = 4
    public private(set) var attempts = 0

    public init(initial: TimeInterval = 0.25, maximum: TimeInterval = 4) {
        self.initial = initial
        self.maximum = maximum
    }

    public mutating func nextDelay() -> TimeInterval {
        defer { attempts += 1 }
        return min(maximum, initial * pow(2, Double(min(attempts, 16))))
    }

    public mutating func reset() { attempts = 0 }
}
