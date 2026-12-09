import SwiftUI
import FetherCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showLog = false
    @State private var verifying = false
    @State private var lostPad: String?
    @State private var lastPadName: String?
    @State private var hideTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        ZStack {
            Theme.enamel.ignoresSafeArea()
            VStack(spacing: Theme.gap) {
                TopBar(showSettings: $showSettings, showLog: $showLog)
                ControlBar()
                Group {
                    if model.usingGamepad {
                        GamepadPanel(verifying: verifying) { verifying = true; scheduleHide() }
                            .transition(.opacity)
                    } else {
                        HStack(spacing: Theme.gap) {
                            StickView(value: $model.leftStick, label: "L", active: model.enabled,
                                      onEngage: model.stickEngaged)
                            ButtonGrid()
                                .frame(width: Theme.centerWidth)
                            StickView(value: $model.rightStick, label: "R", active: model.enabled,
                                      onEngage: model.stickEngaged)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.usingGamepad)
            }
            .padding(.horizontal, Theme.edge)
            .padding(.top, Theme.edgeTop)
            .padding(.bottom, Theme.edgeBottom)
            if let lostPad {
                Text("Controller lost: \(lostPad). Touch controls are back.")
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.enamel)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.amber, in: RoundedRectangle(cornerRadius: Theme.radius))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, Theme.gap * 2)
                    .transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .onChange(of: model.gamepads.active?.id) { old, new in
            if new != nil {
                verifying = true
                scheduleHide()
            } else if old != nil {
                verifying = false
                lostPad = lastPadName ?? "Controller"
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation(reduceMotion ? nil : .default) { lostPad = nil }
                }
            }
        }
        .onChange(of: model.gamepads.active?.name) { _, name in if let name { lastPadName = name } }
        .tint(Theme.accent)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environment(model)
        }
        .sheet(isPresented: $showLog) {
            LogView()
                .environment(model)
        }
    }
}

extension ContentView {
    /// The raw mapping view is for confirming a new controller; it hides itself.
    fileprivate func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .default) { verifying = false }
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showSettings: Bool
    @Binding var showLog: Bool

    var body: some View {
        HStack(spacing: Theme.gap) {
            FetherWordmark()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    StatusStrip(status: status(now: context.date))
                    // Always laid out so the hint appearing never shifts the controls below.
                    let hint = hint(now: context.date)
                    HStack(spacing: 6) {
                        StationMark(state: .waiting, size: 10)
                        Text(hint ?? " ")
                            .font(.fetherCaption)
                            .foregroundStyle(Theme.amber)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .opacity(hint == nil ? 0 : 1)
                    .accessibilityHidden(hint == nil)
                }
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(model.host)
                    .font(.fetherCaption.monospaced())
                    .foregroundStyle(Theme.porcelainDim)
                    .lineLimit(1).truncationMode(.middle)
                Text(model.layout.name)
                    .font(.fetherCaption)
                    .foregroundStyle(Theme.porcelainDim)
                    .lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: 200, alignment: .trailing)
            .layoutPriority(-1)
            if let pad = model.gamepads.active {
                Label(pad.name, systemImage: "gamecontroller.fill")
                    .font(.fetherCaption)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(model.usingGamepad ? Theme.green : Theme.porcelainDim)
                    .accessibilityLabel("Controller \(pad.name)\(model.usingGamepad ? ", driving" : "")")
            }
            Button {
                showLog = true
            } label: {
                Image(systemName: "text.alignleft")
                    .font(.title3)
                    .foregroundStyle(Theme.porcelain)
                    .frame(width: Theme.minTouch, height: Theme.minTouch)
            }
            .accessibilityLabel("Log")
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.porcelain)
                    .frame(width: Theme.minTouch, height: Theme.minTouch)
            }
            .accessibilityLabel("Settings")
        }
    }

    private func live(_ ping: String?) -> String { ping.map { "Live · \($0)" } ?? "Live" }

    private func hint(now: Date) -> String? {
        if let since = model.connectingSince, !model.connection.isConnected,
           now.timeIntervalSince(since) > 6 {
            return "Not reaching the robot? Check Wi-Fi and Settings › Privacy › Local Network."
        }
        return nil
    }

    /// One status for the whole path, worst problem first: link, then robot, then drive.
    private func status(now: Date) -> Status {
        switch model.connection {
        case .disconnected:
            return Status(headline: "Offline", detail: nil, state: .fault)
        case .connecting:
            return Status(headline: "Waiting", detail: "connecting", state: .waiting)
        case let .connected(rtt):
            let ping = rtt.map { String(format: "%.0f ms", max($0, 1)) }
            guard let robot = model.robotState else {
                if let since = model.connectedSince, now.timeIntervalSince(since) > 3 {
                    return Status(headline: "Robot not reporting", detail: ping, state: .fault)
                }
                return Status(headline: "Waiting", detail: ping.map { "robot · \($0)" } ?? "robot", state: .waiting)
            }
            if model.enabled {
                switch robot {
                case .teleop: return Status(headline: "Enabled, teleop", detail: live(ping), state: .holds)
                case .auto: return Status(headline: "Enabled, auto", detail: live(ping), state: .holds)
                case .disabled: return Status(headline: "Pending", detail: live(ping), state: .waiting)
                }
            }
            return Status(headline: "Disabled", detail: live(ping), state: .idle)
        }
    }
}

struct Status {
    let headline: String
    let detail: String?
    let state: StationState
}

/// The whole connection in one line: a mark, one phrase, and the round-trip time.
/// State is always mark plus words, never color alone.
struct StatusStrip: View {
    let status: Status

    var body: some View {
        HStack(spacing: 8) {
            StationMark(state: status.state, size: 14)
            Text(status.headline)
                .font(.fetherMono(.body, size: 16, weight: .semibold))
                .foregroundStyle(status.state.textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail = status.detail {
                Text(detail)
                    .font(.fetherCaption.monospacedDigit())
                    .foregroundStyle(Theme.porcelainDim)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
