import SwiftUI
import FetherCore

/// Mode picker, Enable/Disable, and Log. The robot's reported state lives in
/// the transit chain above, so this bar is only things the driver presses.
struct ControlBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Mode over the left stick, Enable over the button grid.
        HStack(spacing: Theme.gap) {
            ModeSwitch(mode: $model.mode)
                .frame(maxWidth: .infinity)

            Button {
                model.setEnabled(!model.enabled)
            } label: {
                Text(model.enabled ? "DISABLE" : "ENABLE")
                    .font(.fetherAction)
            }
            .buttonStyle(FetherButtonStyle(fill: model.enabled ? Theme.amber : Theme.green, ink: Theme.enamel,
                                           height: Theme.enableHeight))
            .disabled(!model.enabled && !model.canEnable)
            .accessibilityHint(model.canEnable ? "" : "Connect to the robot first")
            .frame(width: Theme.centerWidth)

            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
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
                    Text(option.title)
                        .font(.fetherAction)
                        .foregroundStyle(selected ? Theme.onAccent : Theme.porcelain)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTouch)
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

/// Every action button: 44pt tall (Enable 52), 4pt corners, flat fill. Dims when disabled, presses to 85%.
struct FetherButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let fill: Color
    let ink: Color
    var stroke: Color = .clear
    var height: CGFloat = Theme.minTouch

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? ink : Theme.porcelainDim)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(isEnabled ? fill : Theme.enamelHigh,
                        in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius)
                .stroke(isEnabled ? stroke : Theme.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
