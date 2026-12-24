import SwiftUI
import FetherCore

/// Vertical: the control panel. Drive, Log and Settings behind a drawn tab bar.
struct PanelScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SceneStorage("panelTab") private var tab: PanelTab = .drive

    var body: some View {
        ZStack {
            Theme.enamel.ignoresSafeArea()
            EdgeGlow(glow: model.glow)
            VStack(spacing: 0) {
                PanelHeader()
                Group {
                    switch tab {
                    case .drive: DriveTab()
                    case .log: LogTab()
                    case .settings: SettingsTab()
                    }
                }
                .frame(maxHeight: .infinity)
                .overlay {
                    if let step = model.tour, let t = step.tab {
                        PanelTour(step: step, tab: t).transition(.opacity)
                    }
                }
                PanelTabBar(tab: $tab)
                    .allowsHitTesting(model.tour == nil)
            }
            if model.tour == .turn {
                TurnSidewaysView().transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.tour)
        .onAppear {
            // The panel is rebuilt on each turn upright, so this catches the first return from the controller.
            if model.panelStartsOnDrive {
                tab = .drive
                model.panelStartsOnDrive = false
            }
            if let t = DebugPreview.tab { tab = t }
        }
        .onChange(of: model.tour, initial: true) { _, step in if let t = step?.tab { tab = t } }
    }
}

enum PanelTab: String, CaseIterable {
    case drive, log, settings

    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .drive: return "steeringwheel"
        case .log: return "text.alignleft"
        case .settings: return "slider.horizontal.3"
        }
    }
}

private struct PanelHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        FetherHeader {
            HStack(spacing: 8) {
                StationMark(state: model.glow.mark, size: 12, color: model.glow.color)
                Text(model.glow.title)
                    .font(.fetherAction)
                    .fetherChromeType()
                    .foregroundStyle(Theme.porcelain)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct PanelTabBar: View {
    @Binding var tab: PanelTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PanelTab.allCases, id: \.self) { t in
                let selected = t == tab
                Button {
                    tab = t
                } label: {
                    VStack(spacing: 5) {
                        // Selection is a rule of ink above the item, not a color.
                        (selected ? Theme.accent : Color.clear).frame(height: 2)
                        Image(systemName: t.symbol)
                            .font(.system(.headline, weight: selected ? .semibold : .regular))
                            .fetherChromeType()
                            .frame(height: 22)
                        Text(t.title)
                            .font(.fetherOverline)
                            .fetherChromeType()
                    }
                    .foregroundStyle(selected ? Theme.porcelain : Theme.porcelainDim)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.horizontal, 12)
        .background(Theme.enamel.opacity(0.92).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
    }
}

// MARK: Drive

struct DriveTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        RuledScrollView {
            VStack(spacing: 22) {
                StateHeadline()
                EnablePair()
                VStack(spacing: 8) {
                    SectionLabel("Mode")
                    InkSegments(options: DriveMode.allCases.map { ($0, $0.title) }, selection: $model.mode, height: 52)
                        .accessibilityLabel("Mode")
                    if model.enabled {
                        Text("Changing mode disables the robot.")
                            .font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(spacing: 8) {
                    SectionLabel("Robot")
                    RobotReadout()
                }
                VStack(spacing: 8) {
                    SectionLabel("Controller")
                    ControllerReadout()
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
    }
}

private struct StateHeadline: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 14) {
                StationMark(state: model.glow.mark, size: 22, color: model.glow.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.glow.title.uppercased())
                        .font(.fetherDisplay)
                        .fetherChromeType()
                        .tracking(1.5)
                        .foregroundStyle(model.glow.color)
                    Text(detail)
                        .font(.fetherCaption)
                        .foregroundStyle(Theme.porcelainDim)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            TroubleshootingButton()
        }
    }

    private var detail: String {
        switch model.glow {
        case .offline: return "Not connected to \(model.host)"
        case .connecting: return "Reaching \(model.host)…"
        case .disabled: return "\(model.mode.title) ready"
        case .pending: return "Waiting for the robot to confirm \(model.mode.title.lowercased())"
        case .enabled: return "Running \(model.mode.title.lowercased())"
        }
    }
}

/// Driver Station style: ENABLE and DISABLE side by side. The one in effect is lit.
private struct EnablePair: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.gap) {
            key("ENABLE", lit: model.enabled, color: model.glow == .pending ? Theme.amber : Theme.green,
                active: model.canEnable) { model.setEnabled(true) }
                .accessibilityHint(model.canEnable ? "" : "Connect to the robot first")
            key("DISABLE", lit: !model.enabled && model.connection.isConnected, color: Theme.scarlet,
                active: true) { model.setEnabled(false) }
        }
        .frame(height: 96)
    }

    private func key(_ title: String, lit: Bool, color: Color, active: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.fetherTitle)
                .fetherChromeType()
                .tracking(2)
                .foregroundStyle(lit ? Theme.onAccent : Theme.porcelain)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(lit ? color : Theme.enamelRaised, in: RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(lit ? color : Theme.outline, lineWidth: 1.5))
                .shadow(color: lit ? color.opacity(0.45) : .clear, radius: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .disabled(!active)
        .opacity(active ? 1 : 0.4)
        .accessibilityAddTraits(lit ? .isSelected : [])
        .animation(.snappy(duration: 0.2), value: lit)
    }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

private struct RobotReadout: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Plate {
            ReadoutRow(label: "Link") {
                Text(link).font(.fetherData).foregroundStyle(Theme.porcelain)
            }
            Rule()
            ReadoutRow(label: "Robot Reports") {
                Text(robot).font(.fetherData).foregroundStyle(Theme.porcelain)
            }
            Rule()
            ReadoutRow(label: "Battery") {
                BatteryReadout(volts: model.robotBattery).font(.fetherData)
            }
            Rule()
            ReadoutRow(label: "Wi-Fi") {
                NetworkLine(font: .fetherData)
            }
            Rule()
            ReadoutRow(label: "Host") {
                Text(model.host).font(.fetherData).foregroundStyle(Theme.porcelainDim)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private var link: String {
        switch model.connection {
        case .disconnected: return "Offline"
        case .connecting: return "Connecting"
        case let .connected(rtt): return rtt.map { String(format: "Live · %.0f ms", max($0, 1)) } ?? "Live"
        }
    }

    private var robot: String {
        guard model.connection.isConnected else { return "--" }
        guard model.robotCodeRunning else { return "No Robot Code" }
        return model.robotState.map { $0.rawValue.capitalized } ?? "--"
    }
}

private struct ControllerReadout: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Plate {
            if let pad = model.gamepads.active {
                ReadoutRow(label: pad.category) {
                    HStack(spacing: 8) {
                        Image(systemName: "gamecontroller.fill")
                        Text(pad.name).lineLimit(1)
                    }
                    .font(.fetherData)
                    .foregroundStyle(Theme.porcelain)
                }
                if let level = pad.batteryLevel, level > 0 {
                    Rule()
                    ReadoutRow(label: "Controller Battery") {
                        Text(pad.charging ? "Charging · \(Int(level * 100))%" : "\(Int(level * 100))%")
                            .font(.fetherData).foregroundStyle(Theme.porcelain)
                    }
                }
                Rule()
                TimelineView(.animation) { _ in
                    let snap = model.gamepads.snapshot(deadZone: model.deadZone)
                    GamepadView(state: snap.map(PadState.init(snapshot:)) ?? PadState())
                }
                .aspectRatio(CanvasMap.canvas, contentMode: .fit)
                .padding(14)
                .accessibilityLabel("Live controller input")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No Controller")
                        .font(.fetherHeadline)
                        .foregroundStyle(Theme.porcelain)
                    Text("Connect a Bluetooth or USB controller to drive from this screen. Rotate to landscape for touch controls.")
                        .font(.fetherLabel)
                        .foregroundStyle(Theme.porcelainDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
    }
}

// MARK: Troubleshooting

/// The box around a text field in an InfoSheet.
private struct SheetField<Content: View>: View {
    let focused: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.fetherData)
            .foregroundStyle(Theme.porcelain)
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(Theme.enamelRaised, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius)
                .stroke(focused ? Theme.outline : Theme.hairline, lineWidth: 1))
    }
}

/// The ? that opens the troubleshooting sheet, on the Drive tab and the controller.
struct TroubleshootingButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showTroubleshooting = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(.title3))
                .foregroundStyle(Theme.porcelainDim)
                .frame(width: Theme.minTouch, height: Theme.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Troubleshooting")
    }
}

/// A branded sheet for one explanation or confirmation: the Troubleshooting sheet's header,
/// a scrolling body, and an optional main action. Replaces the system alert.
struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let message: String
    /// The main action's label, when there is one. It runs after the sheet closes.
    var action: String?
    /// The header button that closes without acting.
    var dismissLabel = "Done"
    /// A second way out, under the main action.
    var otherAction: String?
    /// Adds a field for the start of a Wi-Fi network's name.
    var networkName: Binding<String>?
    /// Adds a Wi-Fi password field above the action.
    var password: Binding<String>?
    var perform: () -> Void = {}
    var performOther: () -> Void = {}

    private static let inset: CGFloat = 28
    /// The header's and the text's heights, once measured; the sheet is exactly as tall as both.
    @State private var headerHeight: CGFloat = 70
    @State private var textHeight: CGFloat = 200
    private enum Field { case name, password }
    @FocusState private var focus: Field?

    /// iOS refuses Wi-Fi passwords under 8 characters (blank means an open network)
    /// and starts of names under 3.
    private var entryValid: Bool {
        if let name = networkName?.wrappedValue, name.trimmingCharacters(in: .whitespaces).count < 3 { return false }
        guard let count = password?.wrappedValue.count else { return true }
        return count == 0 || count >= 8
    }

    private func act() {
        dismiss()
        perform()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.fetherHeadline)
                    .foregroundStyle(Theme.porcelain)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(dismissLabel) { dismiss() }
                    .font(.fetherAction)
                    .fetherChromeType()
                    .foregroundStyle(Theme.porcelain)
                    .frame(minHeight: Theme.minTouch)
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            RuledScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(message)
                        .font(.fetherBody)
                        .foregroundStyle(Theme.porcelain)
                        .fixedSize(horizontal: false, vertical: true)
                    if let networkName {
                        SheetField(focused: focus == .name) {
                            TextField("", text: networkName,
                                      prompt: Text("SYSTEMCORE").foregroundStyle(Theme.porcelainDim))
                                .focused($focus, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focus = .password }
                                .accessibilityLabel("Start of the network name")
                        }
                    }
                    if let password {
                        SheetField(focused: focus == .password) {
                            SecureField("", text: password,
                                        prompt: Text("Password").foregroundStyle(Theme.porcelainDim))
                                .focused($focus, equals: .password)
                                .submitLabel(.join)
                                .onSubmit { if entryValid { act() } }
                                .accessibilityLabel("Wi-Fi password")
                        }
                        .onAppear { focus = .password }
                    }
                    if let action {
                        Button(action: act) {
                            Text(action).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(InkButtonStyle(height: 50))
                        .disabled(!entryValid)
                    }
                    if let otherAction {
                        Button {
                            dismiss()
                            performOther()
                        } label: {
                            Text(otherAction).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(InkButtonStyle(height: 50))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Self.inset)
                .padding(.vertical, 20)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.enamel.ignoresSafeArea())
        .presentationDetents([.height(headerHeight + textHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.enamel)
    }
}

struct TroubleshootingSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Side margin for the header and body, so the text lines up under the title.
    private static let inset: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Troubleshooting")
                    .font(.fetherHeadline)
                    .foregroundStyle(Theme.porcelain)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .font(.fetherAction)
                    .fetherChromeType()
                    .foregroundStyle(Theme.porcelain)
                    .frame(minHeight: Theme.minTouch)
            }
            // Clear of the sheet's rounded corners and the drag indicator.
            .padding(.horizontal, Self.inset)
            .padding(.top, 20)
            .padding(.bottom, 8)
            RuledScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("This phone is the robot's Driver Station: it enables the robot and sends a controller, so no laptop is needed.")
                        .font(.fetherBody)
                        .foregroundStyle(Theme.porcelain)
                    group("Connecting")
                    item("Stuck on connecting",
                         "Join the robot's Wi-Fi, then check the host in Settings: pick the Systemcore AP preset (172.30.0.1), or enter your team number for the robot radio. No round-trip time on the status pill means no connection.")
                    item("Local Network access",
                         "If you declined the prompt, nothing connects. Turn Fether on in Settings > Privacy & Security > Local Network.")
                    item("Amber Wi-Fi line",
                         "Tap it to see why: Wi-Fi off or not joined, the wrong network, or a connection setting that doesn't fit the network you're on. Where it can, it offers a one-tap fix, and it remembers the last five networks the robot was driven on.")
                    item("Won't connect or enable",
                         "Close the official Driver Station first: a Systemcore listens to one at a time. If another sender was active, the robot ignores this phone until that one has been silent for 5 seconds.")

                    group("The robot")
                    item("\"No Robot Code\"",
                         "The robot program isn't running: it crashed or is still starting. The Log tab shows its output, including tracebacks.")
                    item("Enabled, but nothing moves",
                         "Fether is doing its part when the robot reports enabled. Check the robot's own logs for a CAN or motor controller problem. On community Raspberry Pi images with a CAN FD HAT, the bus can go bus-off: put can_s0=classic 1000000 in /etc/can_bus_mode on the robot and reboot.")
                    item("Robot won't enable after an e-stop",
                         "The official Driver Station's e-stop (spacebar) latches on the Systemcore until its daemon restarts: run sudo systemctl restart mrccomm, or reboot the robot. Fether never sends an e-stop.")
                    item("Disabled after robot code restarts",
                         "By design. When robot code stops or restarts, Fether disables, and you enable again on purpose.")

                    group("Controls")
                    item("Enable and disable",
                         "Enable: three fingers down and swipe up, to about half the screen. Lifting early cancels. Disable: touch with three fingers. In portrait, use the ENABLE and DISABLE buttons on the Drive tab.")
                    item("Dropped back to disabled",
                         "Losing the connection, a reconnect, locking the phone, switching apps, changing mode, and Fether freezing for a moment all disable the robot. If the robot stops hearing the phone, its motors cut within about 0.2 seconds.")
                    item("Touch input does nothing in portrait",
                         "The touch pad is only on screen in landscape. A game controller still drives in portrait.")
                    item("Robot ignores a held stick",
                         "After every connect, and when the input device changes, Fether sends zeros until the sticks have been neutral once. Release them and it takes over.")

                    group("Game controllers")
                    item("Controller not detected",
                         "Plug it into the USB-C port or pair it over Bluetooth. iOS recognizes Xbox, PlayStation DualSense and DualShock 4, Switch Pro and MFi controllers. Generic USB or DirectInput pads aren't supported by any App Store app.")
                    item("Wrong buttons in robot code",
                         "WPILib 2027 numbers buttons from 0, and the D-pad is buttons 11 to 14, not a POV. The Xbox/Guide button is never sent. Read the controller as XboxController(0) or CommandXboxController(0).")
                    item("Two controllers",
                         "The one touched last drives.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Self.inset)
                .padding(.vertical, 20)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.enamel.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.enamel)
    }

    private func group(_ title: String) -> some View {
        Text(title)
            .font(.fetherHeadline)
            .foregroundStyle(Theme.porcelain)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 8)
    }

    private func item(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)
            Text(body)
                .font(.fetherLabel)
                .foregroundStyle(Theme.porcelainDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
