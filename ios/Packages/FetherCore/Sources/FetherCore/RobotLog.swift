import Foundation

public enum LogLevel: Int, Comparable, CaseIterable, Sendable {
    case debug, info, warn, error

    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warn: return "WARN"
        case .error: return "ERROR"
        }
    }

}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public enum Origin: Sendable { case robot, app }
    public let id: Int
    public var origin: Origin
    public var level: LogLevel
    public var text: String
    public var time: Date
}

/// Accumulates robot console lines and app events, newest last, capped at `limit`.
public struct LogBook: Sendable {
    public static let limit = 500
    public private(set) var entries: [LogEntry] = []
    private var nextID = 0

    public init() {}

    public mutating func appendApp(_ level: LogLevel, _ text: String, at time: Date = Date()) {
        append(.app, level, text, time)
    }

    /// Adds a robot console line (already deduplicated by `DSConsoleDeduper`).
    public mutating func appendRobot(_ level: LogLevel, _ text: String, at time: Date = Date()) {
        append(.robot, level, text, time)
    }

    public mutating func clear() { entries.removeAll() }

    private mutating func append(_ origin: LogEntry.Origin, _ level: LogLevel, _ text: String, _ time: Date) {
        entries.append(LogEntry(id: nextID, origin: origin, level: level, text: text, time: time))
        nextID += 1
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Plain text for sharing: `HH:mm:ss.SSS LEVEL [robot|app] text`.
    public func exportText(minLevel: LogLevel = .debug) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return entries.filter { $0.level >= minLevel }.map {
            "\(f.string(from: $0.time)) \($0.level.label) [\($0.origin == .robot ? "robot" : "app")] \($0.text)"
        }.joined(separator: "\n")
    }
}

/// What the robot reports it is honoring, from its Driver Station status replies.
public enum RobotState: String, Sendable {
    case disabled, teleop, auto
}
