import SwiftUI
import FetherCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showLog = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            Theme.enamel.ignoresSafeArea()
            VStack(spacing: Theme.gap) {
                TopBar(showSettings: $showSettings)
                ControlBar(showLog: $showLog)
                if model.usingGamepad {
                    GamepadPanel()
                } else {
                    HStack(spacing: Theme.gap) {
                        StickView(value: $model.leftStick, label: "L", onEngage: model.stickEngaged)
                        ButtonGrid()
                            .frame(width: Theme.centerWidth)
                        StickView(value: $model.rightStick, label: "R", onEngage: model.stickEngaged)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 8)
        }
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

struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 18) {
            FetherWordmark().padding(.leading, -5)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    TransitChain(stations: stations(now: context.date))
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
                Text(model.layout.name)
                    .font(.fetherCaption)
                    .foregroundStyle(Theme.porcelainDim)
            }
            if let pad = model.gamepads.active {
                Label(pad.name, systemImage: "gamecontroller.fill")
                    .font(.fetherCaption)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(model.usingGamepad ? Theme.green : Theme.porcelainDim)
                    .accessibilityLabel("Controller \(pad.name)\(model.usingGamepad ? ", driving" : "")")
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.porcelain)
                    .frame(width: 44, height: 44)
            }
            .padding(.trailing, -11)
            .accessibilityLabel("Settings")
        }
    }

    private func hint(now: Date) -> String? {
        if let since = model.connectingSince, !model.connection.isConnected,
           now.timeIntervalSince(since) > 6 {
            return "Not reaching the robot? Check Wi-Fi and Settings › Privacy › Local Network."
        }
        return nil
    }

    /// The route, in order: phone, link, robot, drive.
    private func stations(now: Date) -> [Station] {
        let link: Station
        switch model.connection {
        case .disconnected: link = Station(name: "Link", detail: "No link", state: .fault)
        case .connecting: link = Station(name: "Link", detail: "Connecting", state: .waiting)
        case let .connected(rtt):
            link = Station(name: "Link", detail: rtt.map { String(format: "%.0f ms", max($0, 1)) } ?? "Up", state: .holds)
        }

        let robot: Station
        if !model.connection.isConnected {
            robot = Station(name: "Robot", detail: "Offline", state: .idle)
        } else if let state = model.robotState {
            switch state {
            case .estop: robot = Station(name: "Robot", detail: "E-stop", state: .fault)
            case .disabled: robot = Station(name: "Robot", detail: "Disabled", state: .holds)
            case .teleop: robot = Station(name: "Robot", detail: "Teleop", state: .holds)
            case .auto: robot = Station(name: "Robot", detail: "Auto", state: .holds)
            }
        } else if let since = model.connectedSince, now.timeIntervalSince(since) > 3 {
            robot = Station(name: "Robot", detail: "Not reporting", state: .fault)
        } else {
            robot = Station(name: "Robot", detail: "Waiting", state: .waiting)
        }

        let drive: Station
        if model.estopped {
            drive = Station(name: "Drive", detail: "E-stopped", state: .fault)
        } else if model.enabled {
            let live = model.robotState == .teleop || model.robotState == .auto
            drive = Station(name: "Drive", detail: live ? "Enabled" : "Pending", state: live ? .holds : .waiting)
        } else {
            drive = Station(name: "Drive", detail: "Disabled", state: .idle)
        }

        return [Station(name: "Phone", detail: "Ready", state: .holds), link, robot, drive]
    }
}

struct Station: Identifiable {
    let name: String
    let detail: String
    let state: StationState
    var id: String { name }
}

/// The signature move: the connection drawn as one transit line. Track between two
/// stations is lit only when both ends hold; state is always mark plus words.
struct TransitChain: View {
    let stations: [Station]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                if index > 0 {
                    let lit = stations[index - 1].state == .holds && station.state == .holds
                    Rectangle()
                        .fill(lit ? Theme.green : Theme.hairline)
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .padding(.horizontal, 6)
                }
                VStack(spacing: 2) {
                    StationMark(state: station.state, size: 14)
                    Text(station.name.uppercased())
                        .font(.fetherMono(.footnote, size: 12, weight: .semibold))
                        .foregroundStyle(Theme.porcelain)
                    Text(station.detail)
                        .font(.fetherCaption.monospacedDigit())
                        .foregroundStyle(station.state.textColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
