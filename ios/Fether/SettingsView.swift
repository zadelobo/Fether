import FetherCore
import SwiftUI

struct SettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var customHost = ""
    @State private var hostError: String?
    @FocusState private var focus: Field?

    private enum Field { case host, name, team }

    var body: some View {
        @Bindable var model = model
        RuledScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    SectionLabel("Team Info")
                    Plate {
                        InkSegments(options: Program.allCases.map { ($0, $0.rawValue) },
                                    selection: $model.program, height: 44)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        Rule()
                        HStack(spacing: 10) {
                            Text("Team Number").font(.fetherBody).foregroundStyle(Theme.porcelain)
                            Spacer()
                            TextField("", text: $model.teamNumber, prompt: Text("1234").foregroundStyle(Theme.porcelainDim))
                                .focused($focus, equals: .team)
                                .onChange(of: model.teamNumber) { _, t in
                                    let digits = String(t.filter(\.isNumber).prefix(5))
                                    if digits != t { model.teamNumber = digits }
                                }
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .font(.fetherData)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                    }
                }

                VStack(spacing: 8) {
                    SectionLabel("Connection")
                    Plate {
                        if let radio = model.radioHost {
                            presetRow(HostPreset(name: model.program == .ftc ? "Control Hub" : "Robot Radio", host: radio))
                            Rule()
                        }
                        ForEach(HostPreset.all) { preset in
                            presetRow(preset)
                            Rule()
                        }
                        HStack(spacing: 10) {
                            TextField("", text: $customHost,
                                      prompt: Text("Custom Address").foregroundStyle(Theme.porcelainDim))
                                .focused($focus, equals: .host)
                                .onChange(of: customHost) { _, _ in hostError = nil }
                                .keyboardType(.numbersAndPunctuation)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit(applyCustom)
                                .font(.fetherData)
                            Button("Use", action: applyCustom)
                                .buttonStyle(InkButtonStyle(height: 34))
                                .disabled(customHost.trimmingCharacters(in: .whitespaces).isEmpty)
                            if isCustomHost { SelectedMark() }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                    }
                    if let hostError {
                        Text(hostError).font(.fetherCaption).foregroundStyle(Theme.scarlet)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if isCustomHost {
                        Text("Using \(model.host)").font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        note("Custom address example: 10.12.34.2")
                    }
                }

                VStack(spacing: 8) {
                    SectionLabel("Driver Name")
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
                    note("Robot code sees this phone as Fether-\(model.driverName).")
                }

                VStack(spacing: 8) {
                    SectionLabel("Driving")
                    Plate {
                        ReadoutRow(label: "Stick Deadzone") {
                            InkStepper(value: $model.deadZone)
                        }
                        Rule()
                        InkToggle(title: "Phone Haptics", isOn: $model.hapticsOn)
                    }
                }

                VStack(spacing: 8) {
                    SectionLabel("Help")
                    Plate {
                        Button { model.showTroubleshooting = true } label: {
                            ReadoutRow(label: "Troubleshooting") {
                                Image(systemName: "chevron.right")
                                    .font(.system(.footnote, weight: .bold))
                                    .foregroundStyle(Theme.porcelain)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isButton)
                        Rule()
                        Button { model.confirmRestartOnboarding = true } label: {
                            ReadoutRow(label: "Restart Onboarding") {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(.footnote, weight: .bold))
                                    .foregroundStyle(Theme.porcelain)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isButton)
                    }
                    note("Your team number and settings are kept.")
                }

                VStack(spacing: 8) {
                    SectionLabel("About")
                    Plate {
                        ReadoutRow(label: "App") { value(appVersion) }
                        Rule()
                        ReadoutRow(label: "Protocol") { value("FRC Driver Station 2027") }
                        Rule()
                        ReadoutRow(label: "Driver Station") { value(TestedVersions.driverStation) }
                        Rule()
                        ReadoutRow(label: "Systemcore") { value(TestedVersions.systemcore) }
                        Rule()
                        ReadoutRow(label: "WPILib") { value(TestedVersions.wpilib) }
                        Rule()
                        ReadoutRow(label: "Ports") { value("UDP 1110 · TCP 1740") }
                        Rule()
                        linkRow("Compatibility Status", to: Self.compatibilityStatus)
                        Rule()
                        InkToggle(title: "Count My Team", isOn: $model.countTeam)
                        Rule()
                        linkRow("Privacy Policy", to: Self.privacyPolicy)
                    }
                    note("The Driver Station, Systemcore and WPILib versions are the ones Fether was tested with on a robot. Compatibility Status covers newer releases.")
                    note("Count My Team sends your program and team number once, so the developer can count how many teams use Fether. Nothing else is collected.")
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .tint(Theme.accent)
    }

    /// The current address is neither a preset nor the one Team Info produced.
    private var isCustomHost: Bool {
        !HostPreset.all.contains(where: { $0.host == model.host }) && model.host != model.radioHost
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
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.host == preset.host ? .isSelected : [])
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.fetherData).foregroundStyle(Theme.porcelain)
    }

    private func linkRow(_ label: String, to url: URL) -> some View {
        Link(destination: url) {
            ReadoutRow(label: label) {
                Image(systemName: "arrow.up.right")
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(Theme.porcelain)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.fetherLabel)
            .foregroundStyle(Theme.porcelainDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Served by the adoption counter worker (worker/index.js); the same URL goes in App Store Connect.
    static let privacyPolicy = URL(string: "https://fether.zadelobo.com/privacy")!

    /// Published daily by the protocol watch (tools/protocol-watch).
    static let compatibilityStatus = URL(string: "https://fether.zadelobo.com/status")!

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
                .font(.fetherData.monospacedDigit())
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
                .font(.system(.footnote, weight: .bold))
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
            .font(.system(.subheadline, weight: .bold))
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Selected")
    }
}
