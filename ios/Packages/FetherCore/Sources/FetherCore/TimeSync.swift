import Foundation

/// Monotonic local clock in microseconds.
public enum MonotonicClock {
    public static func nowMicros() -> Int64 {
        Int64(DispatchTime.now().uptimeNanoseconds / 1_000)
    }
}

/// Cristian's algorithm as the NT4 spec describes it: keep the offset from the
/// sample with the lowest round-trip time, since that one has the least queueing error.
public struct TimeSync: Sendable {
    /// serverTime = localTime + offset
    public private(set) var offsetMicros: Int64?
    public private(set) var bestRTTMicros: Int64?
    /// Most recent RTT sample, for display.
    public private(set) var lastRTTMicros: Int64?

    public init() {}

    public var isSynced: Bool { offsetMicros != nil }

    /// Feed a server RTT reply. `echoedLocalMicros` is the value the client sent,
    /// `serverMicros` is the reply's timestamp, `nowLocalMicros` is when it arrived.
    public mutating func handleReply(echoedLocalMicros: Int64, serverMicros: Int64, nowLocalMicros: Int64) {
        let rtt = nowLocalMicros - echoedLocalMicros
        guard rtt >= 0 else { return }
        lastRTTMicros = rtt
        if let best = bestRTTMicros, rtt > best { return }
        bestRTTMicros = rtt
        offsetMicros = serverMicros + rtt / 2 - nowLocalMicros
    }

    public func serverTime(localMicros: Int64) -> Int64? {
        offsetMicros.map { localMicros + $0 }
    }

    public mutating func reset() { self = TimeSync() }
}

/// Reconnect delay: 0.25 s doubling to a 4 s cap.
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
