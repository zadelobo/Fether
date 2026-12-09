import SwiftUI
import FetherCore

struct SettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var customHost = ""
    @State private var hostError: String?
    @State private var tutorialQueued = false
    @FocusState private var focus: Field?

    private enum Field { case host, name }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    SectionLabel("Connection")
                    Plate {
                        ForEach(HostPreset.all) { preset in
                            presetRow(preset)
                            Rule()
                        }
                        HStack(spacing: 10) {
                            TextField("", text: $customHost,
                                      prompt: Text("Custom address, e.g. 10.23.67.2").foregroundStyle(Theme.porcelainDim))
                                .focused($focus, equals: .host)
                                .onChange(of: customHost) { _, _ in hostError = nil }
                                .keyboardType(.numbersAndPunctuation)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit(applyCustom)
                                .font(.fetherMono(.body, size: 15))
                            Button("Use", action: applyCustom)
                                .buttonStyle(InkButtonStyle(height: 34))
                                .disabled(customHost.trimmingCharacters(in: .whitespaces).isEmpty)
                            if !HostPreset.all.contains(where: { $0.host == model.host }) { SelectedMark() }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                    }
                    if let hostError {
                        Text(hostError).font(.fetherCaption).foregroundStyle(Theme.scarlet)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if !HostPreset.all.contains(where: { $0.host == model.host }) {
                        Text("Using \(model.host)").font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                VStack(spacing: 8) {
                    SectionLabel("Driver name")
                    Plate {
                        TextField("", text: $model.driverName, prompt: Text("iPhone").foregroundStyle(Theme.porcelainDim))
                            .focused($focus, equals: .name)
                            .onChange(of: model.driverName) { _, name in
                                if name.count > 24 { model.driverName = String(name.prefix(24)) }
                            }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .font(.fetherBody)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 52)
                    }
                    note("The robot sees this phone as Fether-\(model.driverName). For WPILib simulation on a Mac, use the Mac's LAN address.")
                }

                VStack(spacing: 8) {
                    SectionLabel("Driving")
                    Plate {
                        ReadoutRow(label: "Stick dead zone") {
                            InkStepper(value: $model.deadZone)
                        }
                        Rule()
                        InkToggle(title: "Control haptics", isOn: $model.hapticsOn)
                    }
                    note("Enable and disable always buzz, whatever this is set to.")
                }

                VStack(spacing: 8) {
                    SectionLabel("Robot enable")
                    Plate {
                        InkToggle(title: "Act as Driver Station", isOn: $model.actAsDriverStation)
                    }
                    note(model.actAsDriverStation
                         ? "This phone enables the robot itself, so no Driver Station laptop is needed. Close the official Driver Station: a Systemcore listens to one at a time."
                         : "The official Driver Station enables the robot. The phone's Enable only lets its sticks through.")
                }

                VStack(spacing: 8) {
                    SectionLabel("Gestures")
                    Button(tutorialQueued ? "Tutorial plays in landscape" : "Replay gesture tutorial") {
                        model.coachSeen = false
                        tutorialQueued = true
                    }
                    .buttonStyle(InkButtonStyle(height: 48))
                    .frame(maxWidth: .infinity)
                    note("Landscape: three fingers swipe up to enable. Touch with three fingers to disable.")
                }

                VStack(spacing: 8) {
                    SectionLabel("About")
                    Plate {
                        ReadoutRow(label: "App") { value(appVersion) }
                        Rule()
                        ReadoutRow(label: "Protocol") { value("NT4 · /Fether") }
                        Rule()
                        ReadoutRow(label: "Port") { value("5810") }
                    }
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .tint(Theme.accent)
    }

    private func presetRow(_ preset: HostPreset) -> some View {
        Button {
            model.host = preset.host
            hostError = nil
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.fetherBody).foregroundStyle(Theme.porcelain)
                    Text(preset.host).font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                }
                Spacer()
                if model.host == preset.host { SelectedMark() }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.host == preset.host ? .isSelected : [])
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.fetherMono(.body, size: 15)).foregroundStyle(Theme.porcelain)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.fether(.footnote, size: 13))
            .foregroundStyle(Theme.porcelainDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Lenient: any hostname, `.local` name or IP with an optional port. Only obvious mistakes fail.
    static func validate(_ host: String) -> String? {
        if host.contains("://") { return "Enter just the address, without http://" }
        if host.contains("/") { return "Enter just the address, without a path" }
        if host.contains(where: \.isWhitespace) { return "Addresses can't contain spaces" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_:[]"))
        if host.unicodeScalars.contains(where: { !allowed.contains($0) }) { return "That address has characters a host can't use" }
        return nil
    }

    private func applyCustom() {
        let h = customHost.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        hostError = Self.validate(h)
        if hostError == nil {
            model.host = h
            focus = nil
        }
    }
}

/// − value + in ink, for the dead zone (0 to 0.30, steps of 0.02).
private struct InkStepper: View {
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 0) {
            step("minus", -0.02).accessibilityLabel("Decrease")
            Text(String(format: "%.2f", value))
                .font(.fetherMono(.body, size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.porcelain)
                .frame(width: 56)
            step("plus", 0.02).accessibilityLabel("Increase")
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityValue(String(format: "%.2f", value))
    }

    private func step(_ symbol: String, _ delta: Double) -> some View {
        Button {
            value = min(max(((value + delta) * 50).rounded() / 50, 0), 0.30)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.porcelain)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The selected marker: ink, not blue.
struct SelectedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Selected")
    }
}
