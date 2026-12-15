import SwiftUI
import FetherCore

/// Robot console lines (prints, warnings and errors from robot code) interleaved with the app's own events.
struct LogTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage("logMinLevel") private var minLevelRaw = LogLevel.info.rawValue
    @AppStorage("logWrap") private var wrap = true
    @State private var frozen: [LogEntry]?

    private var minLevel: LogLevel { LogLevel(rawValue: minLevelRaw) ?? .info }

    private var entries: [LogEntry] {
        (frozen ?? model.log.entries).filter { $0.level >= minLevel }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Theme.hairline.frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(entries) { entry in
                            row(entry).id(entry.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .overlay { if entries.isEmpty { empty } }
                .onChange(of: entries.last?.id) { _, id in
                    if frozen == nil, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .onAppear { if let id = entries.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
    }

    private var controls: some View {
        // One row when it fits; level and wrap above the icons when text size makes it too wide.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                chips
                Spacer(minLength: 0)
                actions
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) { chips }
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
    }

    @ViewBuilder private var chips: some View {
        Menu {
            Picker("Minimum Level", selection: $minLevelRaw) {
                ForEach(LogLevel.allCases, id: \.rawValue) { level in
                    Text(level.label.capitalized).tag(level.rawValue)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("Level: \(minLevel.label.capitalized)")
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.fetherCaption)
            .fetherChromeType()
            .lineLimit(1)
            .foregroundStyle(Theme.porcelain)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(Theme.enamelHigh, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
        }
        .frame(minHeight: Theme.minTouch)
        .accessibilityLabel("Minimum Level")
        chip(wrap ? "Wrap" : "No Wrap", lit: wrap) { wrap.toggle() }
    }

    @ViewBuilder private var actions: some View {
        icon(frozen == nil ? "pause.fill" : "play.fill", frozen == nil ? "Pause" : "Resume") {
            frozen = frozen == nil ? model.log.entries : nil
        }
        icon("trash", "Clear") {
            model.clearLog()
            if frozen != nil { frozen = [] }
        }
        ShareLink(item: model.log.exportText(minLevel: minLevel)) {
            iconLabel("square.and.arrow.up")
        }
        .accessibilityLabel("Share")
    }

    private func chip(_ title: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.fetherCaption)
                .fetherChromeType()
                .lineLimit(1)
                .foregroundStyle(lit ? Theme.onAccent : Theme.porcelain)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(lit ? Theme.accent : Theme.enamelHigh, in: RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(minHeight: Theme.minTouch)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconLabel(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func iconLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(Theme.porcelain)
            .frame(width: Theme.minTouch, height: Theme.minTouch)
            .contentShape(Rectangle())
    }

    private var empty: some View {
        VStack(spacing: 8) {
            StationMark(state: .idle, size: 14)
            Text("No Log Lines")
                .font(.fetherHeadline)
                .foregroundStyle(Theme.porcelain)
            Text(model.connection.isConnected
                 ? "Nothing at this level yet. Pick a lower level."
                 : "Connect to the robot to see its log.")
                .font(.fetherCaption)
                .foregroundStyle(Theme.porcelainDim)
                .multilineTextAlignment(.center)
        }
        .padding(32)
    }

    private func row(_ e: LogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(e.time, format: .dateTime.hour().minute().second())
                .foregroundStyle(Theme.porcelainDim)
            Text(e.level.label)
                .font(.fetherOverline)
                .foregroundStyle(color(e.level))
                .frame(width: 40, alignment: .leading)
            Text(e.origin == .app ? "app" : "bot")
                .foregroundStyle(Theme.porcelainDim)
            Text(e.text)
                .foregroundStyle(e.origin == .app ? Theme.porcelainDim : Theme.porcelain)
                .lineLimit(wrap ? nil : 1)
                .textSelection(.enabled)
        }
        .font(.fetherCaption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func color(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return Theme.porcelainDim
        case .info: return Theme.porcelain
        case .warn: return Theme.amber
        case .error: return Theme.scarlet
        }
    }
}
