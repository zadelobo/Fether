import SwiftUI
import FetherCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var customHost = ""
    @State private var hostError: String?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    ForEach(HostPreset.all) { preset in
                        Button {
                            model.host = preset.host
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name).font(.fetherBody)
                                    Text(preset.host).font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                                }
                                Spacer()
                                if model.host == preset.host { SelectedMark() }
                            }
                            .frame(minHeight: 44)
                        }
                        .foregroundStyle(Theme.porcelain)
                    }
                    HStack {
                        TextField("Custom address, e.g. 192.168.1.20", text: $customHost)
                            .onChange(of: customHost) { _, _ in hostError = nil }
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.fetherMono(.body, size: 16))
                            .onSubmit(applyCustom)
                        Button("Use", action: applyCustom)
                            .font(.fetherAction)
                            .disabled(customHost.trimmingCharacters(in: .whitespaces).isEmpty)
                        if !HostPreset.all.contains(where: { $0.host == model.host }) { SelectedMark() }
                    }
                    .frame(minHeight: 44)
                    if let error = hostError {
                        Text(error).font(.fetherCaption).foregroundStyle(Theme.scarletText)
                    }
                    TextField("Driver name", text: $model.driverName)
                        .onChange(of: model.driverName) { _, name in
                            if name.count > 24 { model.driverName = String(name.prefix(24)) }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 44)
                } header: {
                    SheetHeader("Connection")
                } footer: {
                    SheetFooter("For WPILib simulation on a Mac, enter the Mac's LAN IP. The robot sees this phone as Fether-\(model.driverName).")
                }

                Section {
                    ForEach(model.layoutDoc.layouts) { layout in
                        NavigationLink {
                            LayoutEditor(layout: layout)
                        } label: {
                            HStack {
                                Text(layout.name)
                                Spacer()
                                Text("\(layout.buttons.count) buttons")
                                    .font(.fetherCaption)
                                    .foregroundStyle(Theme.porcelainDim)
                                if layout.id == model.layoutDoc.selectedID { SelectedMark() }
                            }
                            .frame(minHeight: 44)
                        }
                        .swipeActions(edge: .leading) {
                            Button("Use") { model.selectLayout(layout.id) }.tint(Theme.enamelHigh)
                        }
                    }
                    .onDelete(perform: model.deleteLayouts)
                    Button("New layout", systemImage: "plus", action: model.addLayout)
                        .font(.fetherAction)
                        .frame(minHeight: 44)
                } header: {
                    SheetHeader("Layout")
                }

                Section {
                    if model.gamepads.controllers.isEmpty {
                        Text("No controller connected")
                            .foregroundStyle(Theme.porcelainDim)
                            .frame(minHeight: 44)
                    }
                    ForEach(model.gamepads.controllers) { pad in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pad.name)
                                Text(pad.category).font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
                            }
                            Spacer()
                            if !pad.supported {
                                Text("Unsupported").font(.fetherCaption).foregroundStyle(Theme.amber)
                            } else if pad.id == model.gamepads.active?.id {
                                Text("Active").font(.fetherCaption).foregroundStyle(Theme.green)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    Toggle("Prefer touch controls", isOn: $model.preferTouch)
                        .frame(minHeight: 44)
                } header: {
                    SheetHeader("Controllers")
                } footer: {
                    SheetFooter("USB-C, Lightning with Apple's camera adapter, or Bluetooth. Xbox, DualSense, DualShock 4, Switch Pro and MFi controllers work; generic USB gamepads iOS doesn't recognize don't. The controller you touched last drives. Buttons 1–10 follow WPILib XboxController numbering; 11 and 12 are the triggers.")
                }
            }
            .fetherList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                if !HostPreset.all.contains(where: { $0.host == model.host }) { customHost = model.host }
            }
        }
        .tint(Theme.accent)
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
        if hostError == nil { model.host = h }
    }
}

struct LayoutEditor: View {
    @Environment(AppModel.self) private var model
    @State var layout: ControllerLayout

    var body: some View {
        List {
            Section {
                TextField("Name", text: $layout.name)
                    .frame(minHeight: 44)
                Stepper(value: $layout.columns, in: 1...6) {
                    Text("Columns")
                    Text("\(layout.columns)").font(.fetherMono(.body, size: 16)).foregroundStyle(Theme.porcelainDim)
                }
                .frame(minHeight: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Stick dead zone")
                        Spacer()
                        Text("\(Int(layout.deadZone * 100))%")
                            .font(.fetherMono(.body, size: 16))
                            .foregroundStyle(Theme.porcelainDim)
                    }
                    Slider(value: $layout.deadZone, in: 0...0.5, step: 0.01)
                }
                .padding(.vertical, 4)
                Button("Use") { model.selectLayout(layout.id) }
                    .font(.fetherAction)
                    .frame(minHeight: 44)
                    .disabled(model.layoutDoc.selectedID == layout.id)
            }
            Section {
                ForEach($layout.buttons) { $spec in
                    let number = (layout.buttons.firstIndex(of: spec) ?? 0) + 1
                    HStack {
                        Text("\(number)")
                            .font(.fetherMono(.body, size: 16))
                            .foregroundStyle(Theme.porcelainDim)
                            .frame(width: 28)
                        TextField("Label", text: $spec.label)
                    }
                    .frame(minHeight: 44)
                }
                .onDelete { layout.buttons.remove(atOffsets: $0) }
                .onMove { layout.buttons.move(fromOffsets: $0, toOffset: $1) }
                Button("Add button", systemImage: "plus") {
                    layout.buttons.append(ButtonSpec(label: "\(layout.buttons.count + 1)"))
                }
                .font(.fetherAction)
                .frame(minHeight: 44)
                .disabled(layout.buttons.count >= InputSnapshot.maxButtons)
            } header: {
                SheetHeader("Buttons \(layout.buttons.count) of \(InputSnapshot.maxButtons)")
            } footer: {
                SheetFooter("Order sets the robot button number: the first button is getRawButton(1).")
            }
        }
        .fetherList()
        .navigationTitle(layout.name)
        .toolbar { EditButton() }
        .onChange(of: layout) { _, new in model.updateLayout(new) }
    }
}
