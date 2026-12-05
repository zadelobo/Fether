import SwiftUI
import FetherCore

/// Robot console lines (from the robot library) interleaved with the app's own events.
struct LogView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("logMinLevel") private var minLevelRaw = LogLevel.info.rawValue
    @AppStorage("logShowApp") private var showApp = true
    @AppStorage("logAutoScroll") private var autoScroll = true
    @AppStorage("logWrap") private var wrap = true
    @State private var frozen: [LogEntry]?

    private var minLevel: LogLevel { LogLevel(rawValue: minLevelRaw) ?? .info }

    private var entries: [LogEntry] {
        (frozen ?? model.log.entries).filter {
            $0.level >= minLevel && (showApp || $0.origin == .robot)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(entries) { entry in
                    row(entry)
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                        .listRowBackground(Color.clear)
                        .id(entry.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Theme.enamel)
                .overlay {
                    if entries.isEmpty {
                        ContentUnavailableView("No log lines", systemImage: "text.alignleft",
                                               description: Text(emptyHint))
                    }
                }
                .onChange(of: entries.last?.id) { _, id in
                    if autoScroll, frozen == nil, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .toolbarBackground(Theme.enamel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("Robot log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Toggle(isOn: Binding(get: { frozen != nil },
                                         set: { frozen = $0 ? model.log.entries : nil })) {
                        Label("Pause", systemImage: frozen == nil ? "pause.fill" : "play.fill")
                    }
                    .toggleStyle(.button)
                    Button("Clear", systemImage: "trash") {
                        model.clearLog()
                        if frozen != nil { frozen = [] }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Options", systemImage: "line.3.horizontal.decrease.circle") {
                        Picker("Minimum level", selection: $minLevelRaw) {
                            ForEach(LogLevel.allCases, id: \.rawValue) { Text($0.label.capitalized).tag($0.rawValue) }
                        }
                        Toggle("Show app events", isOn: $showApp)
                        Toggle("Auto-scroll", isOn: $autoScroll)
                        Toggle("Wrap long lines", isOn: $wrap)
                    }
                    ShareLink(item: model.log.exportText(minLevel: minLevel)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var emptyHint: String {
        model.connection.isConnected
            ? "The robot publishes log lines through the Fether library (phone.logInfo(...)). Lower the minimum level in Options to see more."
            : "Connect to the robot to see its log."
    }

    private func row(_ e: LogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(e.time, format: .dateTime.hour().minute().second())
                .foregroundStyle(.secondary)
            Text(e.level.label)
                .font(.caption2.weight(.bold).monospaced())
                .foregroundStyle(color(e.level))
                .frame(width: 44, alignment: .leading)
            Text(e.origin == .app ? "app" : "bot")
                .foregroundStyle(.secondary)
            Text(e.text)
                .foregroundStyle(e.origin == .app ? Color.secondary : Color.primary)
                .lineLimit(wrap ? nil : 1)
        }
        .font(.caption.monospaced())
    }

    private func color(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return Theme.porcelainDim
        case .info: return Theme.porcelain
        case .warn: return Theme.amber
        case .error: return Theme.scarletText
        }
    }
}
