import SwiftUI
import FetherCore

/// Mode picker, Enable/Disable, Log and E-STOP. The robot's reported state lives in
/// the transit chain above, so this bar is only things the driver presses.
struct ControlBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showLog: Bool
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        // Same three columns as the panels below: mode over the left stick, enable over
        // the button grid, log and e-stop over the right stick.
        HStack(spacing: Theme.gap) {
            ModeSwitch(mode: $model.mode)
                .frame(maxWidth: .infinity)

            HStack(spacing: Theme.gap) {
                ForEach(["LB", "RB"], id: \.self) { label in
                    if let index = model.layout.buttons.firstIndex(where: { $0.label == label }) {
                        PadButton(label: label, number: index + 1, pressed: model.pressedButtons.contains(index),
                                  showsNumber: false) { model.setButton(index, pressed: $0) }
                            .frame(height: 44)
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
            .frame(width: Theme.centerWidth)

            HStack(spacing: Theme.gap) {
                Button {
                    showLog = true
                } label: {
                    Label("Log", systemImage: "text.alignleft")
                        .font(.fetherAction)
                }
                .buttonStyle(FetherButtonStyle(fill: Theme.enamelHigh, ink: Theme.porcelain, stroke: Theme.hairline))

                if model.estopped {
                    Button {
                        confirmClear = true
                    } label: {
                        Text("CLEAR E-STOP")
                            .font(.fetherAction)
                    }
                    .buttonStyle(FetherButtonStyle(fill: Theme.enamelHigh, ink: Theme.scarlet, stroke: Theme.scarlet))
                    .confirmationDialog("Clear the e-stop?", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Clear E-Stop") { model.clearEstop() }
                    } message: {
                        Text("The robot stays disabled until you press Enable.")
                    }
                }

                Button {
                    model.setEnabled(!model.enabled)
                } label: {
                    Text(model.enabled ? "DISABLE" : "ENABLE")
                        .font(.fetherAction)
                }
                .buttonStyle(FetherButtonStyle(fill: model.enabled ? Theme.amber : Theme.green, ink: Theme.enamel))
                .disabled(!model.enabled && !model.canEnable)
                .accessibilityHint(model.canEnable ? "" : "Connect to the robot and clear any e-stop first")
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Teleop / Auto. Drawn to the same radius, rule and type as every other control.
struct ModeSwitch: View {
    @Binding var mode: DriveMode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DriveMode.allCases, id: \.self) { option in
                let selected = mode == option
                Button {
                    mode = option
                } label: {
                    Text(option.title.uppercased())
                        .font(.fetherAction)
                        .foregroundStyle(selected ? Theme.onAccent : Theme.porcelain)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Theme.accent : Color.clear)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Theme.enamelHigh)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }
}

/// Every action button: 44pt tall, 4pt corners, flat fill. Dims when disabled, presses to 85%.
struct FetherButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let fill: Color
    let ink: Color
    var stroke: Color = .clear

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? ink : Theme.porcelainDim)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(isEnabled ? fill : Theme.enamelHigh,
                        in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius)
                .stroke(isEnabled ? stroke : Theme.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
