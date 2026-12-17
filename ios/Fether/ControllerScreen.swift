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
        VStack(alignment: .leading, spacing: 8) {
            // On its own line so it never takes width from the headline. The negative
            // padding lines the drawn circle up with the status mark below, and trims the
            // touch frame's empty space so the stack reads as one even column.
            TroubleshootingButton()
                .padding(.leading, -12)
                .padding(.bottom, -10)
            VStack(alignment: .leading, spacing: 8) {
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
            // Room for the box it wears while the name is hidden.
            NetworkLine().padding(.top, 4)
        }
        // The Wi-Fi line's box draws 6 pt below its text; lift the column so the box's
        // bottom edge sits on the stick pads' bottom edge, like the mode label opposite.
        .padding(.bottom, 6)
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
/// While the name can't be shown it's boxed, and tapping explains why before asking for location;
/// while amber, tapping explains why the network doesn't look right.
/// On the controller and in the Drive tab's Robot section.
struct NetworkLine: View {
    @Environment(AppModel.self) private var model
    var font: Font = .fetherCaption
    var spacing: CGFloat = 4
    /// Fixes the icon's width, to line the text up with rows above or below.
    var iconWidth: CGFloat?

    /// The warning being explained, held still while the alert is up even as the network is re-read.
    @State private var explaining: WiFiMonitor.Warning?
    /// Why the name is hidden, while that pop-up is up.
    @State private var explainingName: WiFiMonitor.Warning?

    var body: some View {
        Button(action: tap) {
            HStack(spacing: spacing) {
                Image(systemName: icon).font(.system(.caption2, weight: .bold))
                    .frame(width: iconWidth)
                Text(text)
            }
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // Drawn outside the text's frame, so the box doesn't move it out of line.
            .background {
                if nameExplanation != nil {
                    RoundedRectangle(cornerRadius: Theme.radius)
                        .stroke(Theme.outline, lineWidth: 1)
                        .padding(.horizontal, -8)
                        .padding(.vertical, -6)
                }
            }
            .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(warning == nil && nameExplanation == nil ? "" : "Shows why")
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
        // Not an alert: iOS aligns an alert's title to the leading edge.
        .fullScreenCover(item: $explainingName) { shown in
            NamePopup(title: shown.title, message: shown.message, action: shown.fix?.label ?? "Continue") {
                present(nil)
                if let fix = shown.fix { model.applyWiFiFix(fix) }
            } dismiss: {
                present(nil)
            }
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

    private var nameExplanation: WiFiMonitor.Warning? {
        model.wifi.joining == nil ? WiFiMonitor.nameExplanation(for: model.wifi.reading) : nil
    }

    private func tap() {
        if let warning {
            explaining = warning
        } else {
            present(nameExplanation)
        }
    }

    /// Shows or hides the pop-up without the cover's slide, so it appears in place.
    private func present(_ explanation: WiFiMonitor.Warning?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { explainingName = explanation }
    }

    private var tappable: Bool {
        if model.wifi.joining != nil { return false }
        if warning != nil { return true }
        return nameExplanation != nil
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
        case .hidden: return "Wi-Fi name hidden"
        case .noWiFi: return "Not on Wi-Fi"
        case let .network(ssid):
            return warning.map { "Wi-Fi \(ssid). \($0.title)." } ?? "Wi-Fi \(ssid)"
        }
    }
}

/// A centered pop-up over a dimmed screen, with one action and a way out.
private struct NamePopup: View {
    let title: String
    let message: String
    let action: String
    let confirm: () -> Void
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture(perform: dismiss)
            VStack(spacing: 12) {
                Text(title)
                    .font(.fetherTitle)
                    .foregroundStyle(Theme.porcelain)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.fetherBody)
                    .foregroundStyle(Theme.porcelainDim)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: confirm) {
                    Text(action).frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle(height: 50))
                .padding(.top, 8)
                Button("Not Now", action: dismiss)
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.porcelainDim)
                    .frame(minHeight: Theme.minTouch)
            }
            .multilineTextAlignment(.center)
            .padding(20)
            .background(Theme.enamelHigh, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
            .frame(maxWidth: 340)
            .padding(24)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, dismiss)
        .presentationBackground(.clear)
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

/// Bottom-right: the mode button, and the mark above it (a controller
/// icon instead while a physical controller drives).
struct ModeCluster: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A finger is down on the mode button. The mark above it shows the hold's progress,
    /// since the finger covers the button itself.
    @State private var holding = false

    var body: some View {
        MatchWidthStack(spacing: 14) {
            ZStack {
                // Dims at once; only the fill below takes the full second.
                mark.opacity(holding ? 0.18 : 1)
                    .animation(.easeOut(duration: 0.12), value: holding)
                // The same mark in full ink, wiped in from the bottom over the hold.
                mark
                    .mask {
                        Rectangle().scaleEffect(x: 1, y: holding ? 1 : 0, anchor: .bottom)
                    }
            }
            // Grows as it fills, so the hold reads even from the corner of the eye.
            .scaleEffect(holding ? 1.12 : 1)
            .animation(holding ? .linear(duration: ModeButton.holdTime)
                               : (reduceMotion ? nil : .easeOut(duration: 0.15)), value: holding)
            ModeButton(holding: $holding)
        }
    }

    @ViewBuilder private var mark: some View {
        if let pad = model.gamepads.active {
            Image(systemName: "gamecontroller.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Theme.porcelain)
                .accessibilityLabel("Driving with \(pad.name)")
        } else {
            FetherMark()
        }
    }
}

/// Stacks two views bottom-aligned at the second view's width. The first sits in a slot that is
/// that wide and about as tall as the controller icon is at that width, centered over the second.
/// The square logo fits the slot's height, so it comes out smaller than the button is wide.
private struct MatchWidthStack: Layout {
    var spacing: CGFloat
    /// Slot height as a fraction of its width: the controller icon's proportions.
    static let slotAspect: CGFloat = 0.62

    private func slot(_ button: CGSize, _ proposal: ProposedViewSize) -> CGFloat {
        let h = button.width * Self.slotAspect
        guard let avail = proposal.height else { return h }
        return max(0, min(h, avail - button.height - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let button = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: button.width, height: button.height + spacing + slot(button, proposal))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let button = subviews[1].sizeThatFits(.unspecified)
        let h = slot(button, proposal)
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.maxY - button.height - spacing - h / 2),
                          anchor: .center, proposal: ProposedViewSize(width: button.width, height: h))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - button.height), anchor: .topLeading,
                          proposal: ProposedViewSize(button))
    }
}

/// The mode word in a thin rounded outline, clear inside. Hold for a second to switch
/// between Teleop and Auto; the mark above it fills in as the hold progresses.
struct ModeButton: View {
    @Environment(AppModel.self) private var model
    @Binding var holding: Bool

    static let holdTime = 1.0

    var body: some View {
        let next = model.mode == .teleop ? DriveMode.auto : DriveMode.teleop
        // Both words are laid out hidden, so the button is always as wide as the longer one.
        ZStack {
            ForEach(DriveMode.allCases, id: \.self) { m in
                word(m).opacity(m == model.mode ? 1 : 0)
            }
        }
        .frame(height: 36)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
        .contentShape(Rectangle().inset(by: -4))
        .onLongPressGesture(minimumDuration: Self.holdTime, maximumDistance: 40) {
            model.mode = next
            if model.hapticsOn { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        } onPressingChanged: { down in
            holding = down
        }
        .accessibilityElement()
        .accessibilityLabel("Mode \(model.mode.title)")
        .accessibilityHint("Hold to switch to \(next.title)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.mode = next }
    }

    private func word(_ m: DriveMode) -> some View {
        Text(m.title.uppercased())
            .font(.fetherTitle)
            .fetherChromeType()
            .foregroundStyle(Theme.porcelain)
            .lineLimit(1)
            .padding(.horizontal, 6)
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
