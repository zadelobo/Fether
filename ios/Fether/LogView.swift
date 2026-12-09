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
                .fetherList()
                .overlay {
                    if entries.isEmpty {
                        VStack(spacing: 8) {
                            StationMark(state: .idle, size: 14)
                            Text("No log lines")
                                .font(.fetherMono(.body, size: 16, weight: .semibold))
                                .foregroundStyle(Theme.porcelain)
                            Text(emptyHint)
                                .font(.fetherCaption)
                                .foregroundStyle(Theme.porcelainDim)
                                .multilineTextAlignment(.center)
                        }
                        .padding(32)
                    }
                }
                .onChange(of: entries.last?.id) { _, id in
                    if autoScroll, frozen == nil, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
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
                    Menu("Filters", systemImage: "line.3.horizontal.decrease.circle") {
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
        .tint(Theme.accent)
    }

    private var emptyHint: String {
        model.connection.isConnected
            ? "Nothing at this level yet. Lower the minimum level in Filters to see more."
            : "Connect to the robot to see its log."
    }

    private func row(_ e: LogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(e.time, format: .dateTime.hour().minute().second())
                .foregroundStyle(Theme.porcelainDim)
            Text(e.level.label)
                .font(.fetherMono(.caption2, size: 11, weight: .bold))
                .foregroundStyle(color(e.level))
                .frame(width: 44, alignment: .leading)
            Text(e.origin == .app ? "app" : "bot")
                .foregroundStyle(Theme.porcelainDim)
            Text(e.text)
                .foregroundStyle(e.origin == .app ? Theme.porcelainDim : Theme.porcelain)
                .lineLimit(wrap ? nil : 1)
        }
        .font(.fetherCaption)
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
