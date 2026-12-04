import Foundation

public struct ButtonSpec: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var label: String

    public init(id: UUID = UUID(), label: String) {
        self.id = id
        self.label = label
    }
}

/// A touch layout: the button grid and stick tuning. Button N in the list is
/// robot button N+1 (`getRawButton(1)` is the first button).
public struct ControllerLayout: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var columns: Int
    public var buttons: [ButtonSpec]
    /// Radial dead zone, 0...0.5.
    public var deadZone: Double

    public init(id: UUID = UUID(), name: String, columns: Int, buttons: [ButtonSpec], deadZone: Double) {
        self.id = id
        self.name = name
        self.columns = columns
        self.buttons = buttons
        self.deadZone = deadZone
        sanitize()
    }

    public mutating func sanitize() {
        if buttons.count > InputSnapshot.maxButtons { buttons = Array(buttons.prefix(InputSnapshot.maxButtons)) }
        columns = min(max(columns, 1), 6)
        deadZone = deadZone.isFinite ? min(max(deadZone, 0), 0.5) : 0.1
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = "Layout" }
    }

    public static let standard = ControllerLayout(
        name: "Standard",
        columns: 4,
        buttons: ["A", "B", "X", "Y", "LB", "RB", "Back", "Start"].map { ButtonSpec(label: $0) },
        deadZone: 0.08)

    public static let minimal = ControllerLayout(
        name: "Two buttons",
        columns: 2,
        buttons: ["1", "2"].map { ButtonSpec(label: $0) },
        deadZone: 0.08)
}

/// Saves layouts as one JSON file in a directory (Application Support on iOS).
public struct LayoutStore: Sendable {
    public struct Document: Codable, Equatable, Sendable {
        public var version = 1
        public var layouts: [ControllerLayout]
        public var selectedID: UUID?
    }

    public let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("layouts.json")
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("PhoneDrive", isDirectory: true)
    }

    /// Returns saved layouts, or the built-in defaults if none are saved or the file is unreadable.
    public func load() -> Document {
        guard let data = try? Data(contentsOf: fileURL),
              var doc = try? JSONDecoder().decode(Document.self, from: data),
              !doc.layouts.isEmpty
        else {
            return Document(layouts: [.standard, .minimal], selectedID: ControllerLayout.standard.id)
        }
        for i in doc.layouts.indices { doc.layouts[i].sanitize() }
        if doc.selectedID == nil || !doc.layouts.contains(where: { $0.id == doc.selectedID }) {
            doc.selectedID = doc.layouts.first?.id
        }
        return doc
    }

    public func save(_ doc: Document) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(doc).write(to: fileURL, options: .atomic)
    }
}
