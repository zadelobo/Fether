import SwiftUI
import PhoneDriveCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color(white: 0.07).ignoresSafeArea()
            VStack(spacing: 8) {
                TopBar(showSettings: $showSettings)
                if model.usingGamepad {
                    GamepadPanel()
                } else {
                    HStack(spacing: 12) {
                        StickView(value: $model.leftStick, label: "L", onEngage: model.stickEngaged)
                        ButtonGrid()
                            .frame(maxWidth: 340)
                        StickView(value: $model.rightStick, label: "R", onEngage: model.stickEngaged)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environment(model)
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 10) {
            StatusPill(state: model.connection)
            Text(model.host)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
            if let pad = model.gamepads.active {
                Label(pad.name, systemImage: "gamecontroller.fill")
                    .font(.footnote)
                    .foregroundStyle(model.usingGamepad ? .green : .secondary)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let since = model.connectingSince, context.date.timeIntervalSince(since) > 6 {
                    Text("Not reaching the robot? Check Wi-Fi and Settings › Privacy › Local Network.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Text(model.layout.name)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .padding(6)
            }
            .accessibilityLabel("Settings")
        }
    }
}

struct StatusPill: View {
    let state: ConnectionState

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.footnote.weight(.semibold)).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.18), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch state {
        case .disconnected: return .red
        case .connecting: return .orange
        case .connected: return .green
        }
    }

    private var text: String {
        switch state {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case let .connected(rtt):
            if let rtt { return String(format: "Connected · %.0f ms", max(rtt, 1)) }
            return "Connected"
        }
    }
}
