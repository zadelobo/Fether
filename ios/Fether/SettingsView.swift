import SwiftUI
import FetherCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var customHost = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    ForEach(HostPreset.all) { preset in
                        Button {
                            model.host = preset.host
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(preset.name)
                                    Text(preset.host).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if model.host == preset.host { Image(systemName: "checkmark") }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    HStack {
                        TextField("Custom address, e.g. 192.168.1.20", text: $customHost)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                            .onSubmit(applyCustom)
                        Button("Use", action: applyCustom)
                            .disabled(customHost.trimmingCharacters(in: .whitespaces).isEmpty)
                        if !HostPreset.all.contains(where: { $0.host == model.host }) {
                            Image(systemName: "checkmark")
                        }
                    }
                    TextField("Driver name", text: $model.driverName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Robot")
                } footer: {
                    Text("For WPILib simulation on a Mac, enter the Mac's LAN IP. The robot sees this phone as Fether-\(model.driverName) in NT viewers.")
                }

                Section("Touch layout") {
                    ForEach(model.layoutDoc.layouts) { layout in
                        NavigationLink {
                            LayoutEditor(layout: layout)
                        } label: {
                            HStack {
                                Text(layout.name)
                                Spacer()
                                Text("\(layout.buttons.count) buttons").foregroundStyle(.secondary)
                                if layout.id == model.layoutDoc.selectedID {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Use") { model.selectLayout(layout.id) }.tint(.accentColor)
                        }
                    }
                    .onDelete(perform: model.deleteLayouts)
                    Button("New layout", systemImage: "plus", action: model.addLayout)
                }

                Section {
                    if model.gamepads.controllers.isEmpty {
                        Text("No controller connected").foregroundStyle(.secondary)
                    }
                    ForEach(model.gamepads.controllers) { pad in
                        HStack {
                            Image(systemName: "gamecontroller.fill")
                            VStack(alignment: .leading) {
                                Text(pad.name)
                                Text(pad.category).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !pad.supported {
                                Text("Unsupported").font(.caption).foregroundStyle(Theme.amber)
                            } else if pad.id == model.gamepads.active?.id {
                                Text("Active").font(.caption).foregroundStyle(Theme.green)
                            }
                        }
                    }
                    Toggle("Use touch controls with a controller connected", isOn: $model.preferTouch)
                } header: {
                    Text("Controllers")
                } footer: {
                    Text("Plug in over USB-C (or Lightning with Apple's camera adapter) or pair over Bluetooth. iOS supports Xbox, PlayStation DualSense and DualShock 4, Nintendo Switch Pro, and MFi controllers. Generic USB gamepads that iOS does not recognize cannot be used. The controller last touched drives the robot. Buttons 1–10 follow WPILib XboxController numbering; 11 and 12 are the triggers.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.enamel)
            .listRowBackground(Theme.enamelRaised)
            .toolbarBackground(Theme.enamel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                if !HostPreset.all.contains(where: { $0.host == model.host }) { customHost = model.host }
            }
        }
    }

    private func applyCustom() {
        let h = customHost.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        model.host = h
    }
}

struct LayoutEditor: View {
    @Environment(AppModel.self) private var model
    @State var layout: ControllerLayout

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $layout.name)
                Stepper("Columns: \(layout.columns)", value: $layout.columns, in: 1...6)
                VStack(alignment: .leading) {
                    Text("Stick dead zone: \(Int(layout.deadZone * 100))%")
                    Slider(value: $layout.deadZone, in: 0...0.5, step: 0.01)
                }
                Button("Use this layout") { model.selectLayout(layout.id) }
                    .disabled(model.layoutDoc.selectedID == layout.id)
            }
            Section {
                ForEach($layout.buttons) { $spec in
                    let number = (layout.buttons.firstIndex(of: spec) ?? 0) + 1
                    HStack {
                        Text("\(number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                        TextField("Label", text: $spec.label)
                    }
                }
                .onDelete { layout.buttons.remove(atOffsets: $0) }
                .onMove { layout.buttons.move(fromOffsets: $0, toOffset: $1) }
                Button("Add button", systemImage: "plus") {
                    layout.buttons.append(ButtonSpec(label: "\(layout.buttons.count + 1)"))
                }
                .disabled(layout.buttons.count >= InputSnapshot.maxButtons)
            } header: {
                Text("Buttons (\(layout.buttons.count) of \(InputSnapshot.maxButtons))")
            } footer: {
                Text("Order sets the robot button number: the first button is getRawButton(1).")
            }
        }
        .navigationTitle(layout.name)
        .toolbar { EditButton() }
        .onChange(of: layout) { _, new in model.updateLayout(new) }
    }
}
