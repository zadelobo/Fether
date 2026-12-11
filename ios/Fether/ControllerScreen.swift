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

/// Bottom-left: link state, round trip, robot battery.
struct StatusCluster: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                if let hint = hint(now: ctx.date) {
                    Text(hint)
                        .font(.fetherCaption)
                        .foregroundStyle(Theme.porcelainDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    StationMark(state: model.glow.mark, size: 13, color: model.glow.color)
                    Text(headline)
                        .font(.fetherMono(.subheadline, size: 15, weight: .semibold))
                        .foregroundStyle(Theme.porcelain)
                }
                HStack(spacing: 14) {
                    Text(ping).foregroundStyle(Theme.porcelainDim)
                    BatteryReadout(volts: model.robotBattery)
                }
                .font(.fetherCaption.monospacedDigit())
            }
            .lineLimit(2)
            .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    private var ping: String {
        if case let .connected(rtt) = model.connection, let rtt { return String(format: "%.0f ms", max(rtt, 1)) }
        return "-- ms"
    }

    private var headline: String {
        if model.connection.isConnected, !model.robotCodeRunning {
            return "No robot code"
        }
        return model.glow.title
    }

    private func hint(now: Date) -> String? {
        if let since = model.connectingSince, !model.connection.isConnected, now.timeIntervalSince(since) > 6 {
            return "Check Wi-Fi and Local Network access"
        }
        return nil
    }
}

/// Battery volts, banded: normal ink, amber under 12 V, scarlet with a mark under 11 V.
struct BatteryReadout: View {
    let volts: Double?

    var body: some View {
        HStack(spacing: 4) {
            if let v = volts, v < 11 {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .bold))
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.porcelain)
                        .accessibilityLabel("Driving with \(pad.name)")
                }
                Text(model.mode.title.uppercased())
                    .font(.fetherMono(.title3, size: 22, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(Theme.porcelain)
                    .accessibilityLabel("Mode \(model.mode.title)")
            }
        }
        .lineLimit(2)
        .minimumScaleFactor(0.8)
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
                Text("Works anywhere on the controller, even over the sticks.")
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.porcelainDim)
                Button("Got it", action: done)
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
                .font(.fetherMono(.headline, size: 17, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(color)
            Text(line).font(.fetherLabel).foregroundStyle(Theme.porcelain)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(line)")
    }
}
