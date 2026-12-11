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

    init?(wire: String) {
        switch wire {
        case "debug": self = .debug
        case "info": self = .info
        case "warn": self = .warn
        case "error": self = .error
        default: return nil
        }
    }
}

/// One line from the robot's `/Fether/robot/log` ring buffer.
public struct RobotLogLine: Equatable, Sendable {
    public var seq: Int64
    public var level: LogLevel
    public var text: String

    public init(seq: Int64, level: LogLevel, text: String) {
        self.seq = seq; self.level = level; self.text = text
    }

    /// Parses `"<seq>\t<level>\t<text>"`. Malformed entries are skipped.
    public static func parse(_ entries: [String]) -> [RobotLogLine] {
        entries.compactMap { entry in
            let parts = entry.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let seq = Int64(parts[0]), let level = LogLevel(wire: String(parts[1]))
            else { return nil }
            return RobotLogLine(seq: seq, level: level, text: String(parts[2]))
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

/// Accumulates robot log lines (deduplicated by sequence number) and app events.
public struct LogBook: Sendable {
    public static let limit = 500
    public private(set) var entries: [LogEntry] = []
    private var lastSeq: Int64 = 0
    private var nextID = 0

    public init() {}

    public mutating func appendApp(_ level: LogLevel, _ text: String, at time: Date = Date()) {
        append(.app, level, text, time)
    }

    /// Adds lines newer than any seen. A sequence that moved backwards means the robot
    /// program restarted, so everything is new again.
    public mutating func ingest(_ lines: [RobotLogLine], at time: Date = Date()) {
        guard let newest = lines.map(\.seq).max() else { return }
        if newest < lastSeq {
            append(.app, .warn, "Robot log restarted (robot code restarted)", time)
            lastSeq = 0
        }
        for line in lines.sorted(by: { $0.seq < $1.seq }) where line.seq > lastSeq {
            append(.robot, line.level, line.text, time)
            lastSeq = line.seq
        }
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

/// Robot-reported drive state from `/Fether/robot/state`.
public enum RobotState: String, Sendable {
    case disabled, teleop, auto
}
