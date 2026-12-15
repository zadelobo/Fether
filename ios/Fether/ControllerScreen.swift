import SwiftUI
import FetherCore

/// Horizontal: just the gamepad. Status lives in the two blank corners under
/// the D-pad and face buttons; enable and disable are three-finger gestures.
struct ControllerScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Theme.enamel.ignoresSafeArea()
            EdgeGlow(glow: model.glow, progress: model.enableProgress)
            pad
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            if !model.coachSeen {
                CoachOverlay { model.coachSeen = true }
                    .transition(.opacity)
            }
        }
        .background(
            ThreeFingerGesture(onDown: model.threeFingerDown,
                               onMove: { model.threeFingerMoved(progress: $0) },
                               onEnd: model.threeFingerEnded)
        )
        .animation(.easeInOut(duration: 0.25), value: model.coachSeen)
        // Edge swipes otherwise hold touches near the screen edges while iOS decides whether
        // they open Control Center or Notification Center, which delays the D-pad and face
        // buttons. Deferring makes those panels take a second swipe here.
        .defersSystemGestures(on: .all)
    }

    @ViewBuilder private var pad: some View {
        if model.usingGamepad {
            // Controller input doesn't flow through SwiftUI state; redraw at display rate.
            TimelineView(.animation) { _ in
                let snap = model.gamepads.snapshot(deadZone: model.deadZone)
                GamepadView(state: snap.map(PadState.init(snapshot:)) ?? PadState(), input: nil) {
                    StatusCluster()
                } trailing: {
                    ModeCluster()
                }
            }
        } else {
            GamepadView(state: model.touch, input: PadInput(
                button: { model.setButton($0, pressed: $1) },
                dpad: { model.setDPad($0, pressed: $1) },
                stick: { model.setStick(left: $0, $1) },
                engage: model.stickEngaged)
            ) {
                StatusCluster()
            } trailing: {
                ModeCluster()
            }
        }
    }
}

/// Bottom-left: link state, round trip, robot battery, and the troubleshooting button.
struct StatusCluster: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // On its own line so it never takes width from the headline. The negative
            // padding lines the drawn circle up with the status mark below.
            TroubleshootingButton()
                .padding(.leading, -12)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    StationMark(state: model.glow.mark, size: 13, color: model.glow.color)
                    Text(headline)
                        .font(.fetherAction)
                        .fetherChromeType()
                        .foregroundStyle(Theme.porcelain)
                        // One line always: shrink before wrapping (large text sizes, long states).
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                HStack(spacing: 14) {
                    Text(ping).foregroundStyle(Theme.porcelainDim)
                    BatteryReadout(volts: model.robotBattery)
                }
                .font(.fetherCaption)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
            NetworkLine()
        }
    }

    private var ping: String {
        if case let .connected(rtt) = model.connection, let rtt { return String(format: "%.0f ms", max(rtt, 1)) }
        return "-- ms"
    }

    private var headline: String {
        if model.connection.isConnected, !model.robotCodeRunning {
            return "No Robot Code"
        }
        return model.glow.title
    }
}

/// The Wi-Fi network the phone is on, amber when it doesn't look like the robot's.
/// Tapping asks for location the first time (iOS needs it to show the name),
/// and while amber explains why the network doesn't look right.
/// On the controller and in the Drive tab's Robot section.
struct NetworkLine: View {
    @Environment(AppModel.self) private var model
    var font: Font = .fetherCaption

    /// The warning being explained, held still while the alert is up even as the network is re-read.
    @State private var explaining: WiFiMonitor.Warning?

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(.caption2, weight: .bold))
                Text(text)
            }
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(warning == nil ? "" : "Shows why")
        .alert(explaining?.title ?? "",
               isPresented: Binding(get: { explaining != nil }, set: { if !$0 { explaining = nil } }),
               presenting: explaining) { shown in
            if let fix = shown.fix {
                Button(fix.label) { model.applyWiFiFix(fix) }
            }
            Button("OK", role: .cancel) {}
        } message: { shown in
            Text(shown.message)
        }
        .onChange(of: model.wifi.joinFailure) { _, failure in
            guard let failure else { return }
            explaining = WiFiMonitor.Warning(title: "Couldn't Join", message: failure)
            model.wifi.joinFailure = nil
        }
        .onAppear(perform: model.wifi.start)
        .onDisappear(perform: model.wifi.stop)
    }

    private var warning: WiFiMonitor.Warning? { model.wifiWarning }

    private func tap() {
        if let warning {
            explaining = warning
        } else {
            model.wifi.tap()
        }
    }

    private var tappable: Bool {
        if model.wifi.joining != nil { return false }
        if warning != nil { return true }
        switch model.wifi.reading {
        case .notAsked, .hidden: return true
        default: return false
        }
    }

    private var wrong: Bool { warning != nil }

    private var text: String {
        if let ssid = model.wifi.joining { return "Joining \(ssid)\u{2026}" }
        switch model.wifi.reading {
        case .notAsked: return "Show Wi-Fi Name"
        case .hidden: return "Wi-Fi Name Hidden"
        case .noWiFi: return "No Wi-Fi"
        case let .network(ssid): return ssid
        }
    }

    private var icon: String {
        if wrong { return "wifi.exclamationmark" }
        if case .hidden = model.wifi.reading { return "wifi.slash" }
        return "wifi"
    }

    private var color: Color {
        if wrong { return Theme.amber }
        if case .network = model.wifi.reading { return Theme.porcelain }
        return Theme.porcelainDim
    }

    private var accessibilityText: String {
        if let ssid = model.wifi.joining { return "Joining Wi-Fi \(ssid)" }
        switch model.wifi.reading {
        case .notAsked: return "Show Wi-Fi network name"
        case .hidden: return "Wi-Fi name hidden. Allow location in Settings to show it."
        case .noWiFi: return "Not on Wi-Fi"
        case let .network(ssid):
            return warning.map { "Wi-Fi \(ssid). \($0.title)." } ?? "Wi-Fi \(ssid)"
        }
    }
}

/// Battery volts, banded: normal ink, amber under 12 V, scarlet with a mark under 11 V.
struct BatteryReadout: View {
    let volts: Double?

    var body: some View {
        HStack(spacing: 4) {
            if let v = volts, v < 11 {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(.caption2, weight: .bold))
            }
            Text(volts.map { String(format: "%.1f V", $0) } ?? "-- V")
        }
        .foregroundStyle(color)
        .accessibilityLabel(volts.map { String(format: "Battery %.1f volts", $0) } ?? "Battery unknown")
    }

    private var color: Color {
        guard let v = volts else { return Theme.porcelainDim }
        if v < 11 { return Theme.scarlet }
        if v < 12 { return Theme.amber }
        return Theme.porcelain
    }
}

/// Bottom-right: what Enable will start, which controller drives, and how to enable.
struct ModeCluster: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let caption {
                Text(caption)
                    .font(.fetherCaption)
                    .foregroundStyle(model.enableProgress != nil ? Theme.green : Theme.porcelainDim)
                    .multilineTextAlignment(.trailing)
            }
            HStack(spacing: 10) {
                if let pad = model.gamepads.active {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Theme.porcelain)
                        .accessibilityLabel("Driving with \(pad.name)")
                }
                Text(model.mode.title.uppercased())
                    .font(.fetherTitle)
                    .tracking(1.5)
                    .foregroundStyle(Theme.porcelain)
                    .accessibilityLabel("Mode \(model.mode.title)")
            }
        }
        .lineLimit(2)
        .animation(.easeInOut(duration: 0.2), value: caption)
    }

    private var caption: String? {
        if model.enableProgress != nil { return "Keep swiping up" }
        if model.glow == .disabled, !model.enabledThisSession { return "Three fingers, swipe up to enable" }
        return nil
    }
}

/// First run: shows the two gestures once, replayable from Settings.
struct CoachOverlay: View {
    let done: () -> Void

    var body: some View {
        ZStack {
            Theme.enamel.opacity(0.94).ignoresSafeArea()
            VStack(spacing: 28) {
                HStack(spacing: 56) {
                    demo(up: true, color: Theme.green, title: "Enable", line: "Three fingers, swipe up")
                    demo(up: false, color: Theme.scarlet, title: "Disable", line: "Touch with three fingers")
                }
                Button("Got It", action: done)
                    .buttonStyle(InkButtonStyle())
                    .frame(width: 180)
            }
            .padding(24)
        }
        .accessibilityElement(children: .contain)
    }

    private func demo(up: Bool, color: Color, title: String, line: String) -> some View {
        VStack(spacing: 14) {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                // Up: travel then fade. Down: press and release in place.
                let y = up ? 40 - 80 * min(t / 0.7, 1) : 0
                let fade = up ? (t < 0.75 ? 1 : max(0, 1 - (t - 0.75) * 5)) : (t < 0.4 ? 1 : 0.25)
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Theme.hairline, lineWidth: 1)
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(color)
                                .frame(width: 22, height: 22)
                                .shadow(color: color.opacity(0.7), radius: 10)
                        }
                    }
                    .offset(y: y)
                    .opacity(fade)
                }
                .frame(width: 170, height: 130)
            }
            Text(title.uppercased())
                .font(.fetherTitle)
                .tracking(1.2)
                .foregroundStyle(color)
            Text(line).font(.fetherLabel).foregroundStyle(Theme.porcelain)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(line)")
    }
}
