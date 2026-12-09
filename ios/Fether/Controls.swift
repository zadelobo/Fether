import SwiftUI
import FetherCore

/// Floating virtual stick: the base appears where the finger lands, the knob
/// follows within one radius, and the value springs to zero on release.
/// Value is unit-circle, up positive.
struct StickView: View {
    @Binding var value: CGPoint
    let label: String
    var active = true
    let onEngage: () -> Void

    @State private var origin: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let radius = max(Theme.minTouch, min(geo.size.width, geo.size.height) * 0.32)
            let center = origin ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Theme.enamelRaised)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
                Circle()
                    .stroke(Theme.porcelain.opacity(origin == nil ? 0.3 : 0.75), lineWidth: 1)
                    .background(Circle().fill(Theme.enamel))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                Circle()
                    .fill(origin == nil ? Theme.porcelainDim.opacity(0.45) : Theme.accent)
                    .frame(width: radius * 0.8, height: radius * 0.8)
                    .position(x: center.x + value.x * radius, y: center.y - value.y * radius)
                Text(label)
                    .font(.fetherMono(.caption, size: 12, weight: .semibold))
                    .foregroundStyle(Theme.porcelainDim)
                    .padding(Theme.gap)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if !active {
                    Text("Disabled")
                        .font(.fetherCaption)
                        .foregroundStyle(Theme.porcelainDim)
                        .padding(Theme.gap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            .opacity(active ? 1 : 0.5)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { g in
                        if origin == nil {
                            origin = g.startLocation
                            onEngage()
                        }
                        let o = origin ?? g.startLocation
                        var dx = (g.location.x - o.x) / radius
                        var dy = -(g.location.y - o.y) / radius
                        let mag = (dx * dx + dy * dy).squareRoot()
                        if mag > 1 { dx /= mag; dy /= mag }
                        value = CGPoint(x: dx, y: dy)
                    }
                    .onEnded { _ in
                        origin = nil
                        value = .zero
                    }
            )
        }
        .accessibilityLabel("\(label) stick")
        .accessibilityValue(active ? "" : "Disabled")
    }
}

/// Center cluster, laid out like a controller: D-pad on the left, A/B/X/Y diamond on the
/// right. Bumpers sit in a row above; any other layout buttons run in a row underneath.
/// Button N in the layout is robot button N.
struct ButtonGrid: View {
    @Environment(AppModel.self) private var model

    static let bumpers: Set<String> = ["LB", "RB"]
    static let face = ["A", "B", "X", "Y"]

    var body: some View {
        let buttons = Array(model.layout.buttons.enumerated())
        let hasFace = Self.face.allSatisfy { f in buttons.contains { $0.element.label == f } }
        let extras = buttons.filter {
            !Self.bumpers.contains($0.element.label) && !(hasFace && Self.face.contains($0.element.label))
        }
        VStack(spacing: Theme.gap) {
            bumperRow(buttons)
            if hasFace {
                GeometryReader { geo in
                    let side = min(geo.size.height, (geo.size.width - Theme.gap) / 2)
                    HStack(spacing: Theme.gap) {
                        DPad().frame(width: side, height: side)
                        FaceDiamond(buttons: buttons).frame(width: side, height: side)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            if !extras.isEmpty {
                HStack(spacing: Theme.gap) {
                    ForEach(extras, id: \.element.id) { index, spec in
                        PadButton(label: spec.label, number: index + 1,
                                  pressed: model.pressedButtons.contains(index)) { model.setButton(index, pressed: $0) }
                    }
                }
                .frame(height: hasFace ? 56 : nil)
                .frame(maxHeight: hasFace ? nil : .infinity)
            }
        }
    }
}

extension ButtonGrid {
    /// LB and RB across the top of the cluster, when the layout has them.
    @ViewBuilder func bumperRow(_ buttons: [(offset: Int, element: ButtonSpec)]) -> some View {
        let found = Self.bumpers.sorted().compactMap { label in buttons.first { $0.element.label == label } }
        if !found.isEmpty {
            HStack(spacing: Theme.gap) {
                ForEach(found, id: \.element.id) { index, spec in
                    PadButton(label: spec.label, number: index + 1, pressed: model.pressedButtons.contains(index),
                              showsNumber: false) { model.setButton(index, pressed: $0) }
                }
            }
            .frame(height: Theme.minTouch)
        }
    }
}

/// A/B/X/Y in controller positions: Y top, A bottom, X left, B right.
struct FaceDiamond: View {
    @Environment(AppModel.self) private var model
    let buttons: [(offset: Int, element: ButtonSpec)]

    var body: some View {
        Grid(horizontalSpacing: Theme.gap, verticalSpacing: Theme.gap) {
            GridRow { Color.clear; cell("Y"); Color.clear }
            GridRow { cell("X"); Color.clear; cell("B") }
            GridRow { Color.clear; cell("A"); Color.clear }
        }
    }

    @ViewBuilder private func cell(_ label: String) -> some View {
        if let item = buttons.first(where: { $0.element.label == label }) {
            PadButton(label: label, number: item.offset + 1,
                      pressed: model.pressedButtons.contains(item.offset)) { model.setButton(item.offset, pressed: $0) }
        } else {
            Color.clear
        }
    }
}

/// D-pad. Sent to the robot as a POV angle; adjacent directions held together make a diagonal.
struct DPad: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Grid(horizontalSpacing: Theme.gap, verticalSpacing: Theme.gap) {
            GridRow { Color.clear; arrow("up", "arrowtriangle.up.fill"); Color.clear }
            GridRow { arrow("left", "arrowtriangle.left.fill"); Color.clear; arrow("right", "arrowtriangle.right.fill") }
            GridRow { Color.clear; arrow("down", "arrowtriangle.down.fill"); Color.clear }
        }
    }

    private func arrow(_ name: String, _ symbol: String) -> some View {
        let on = model.dpadHeld.contains(name)
        return RoundedRectangle(cornerRadius: Theme.radius)
            .fill(on ? Theme.accent : Theme.enamelHigh)
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.hairline, lineWidth: 1))
            .overlay(Image(systemName: symbol).foregroundStyle(on ? Theme.onAccent : Theme.porcelain))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(on ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.06), value: on)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in model.setDPad(name, pressed: true) }
                .onEnded { _ in model.setDPad(name, pressed: false) })
            .accessibilityLabel("D-pad \(name)")
            .accessibilityAddTraits(.isButton)
    }
}

struct PadButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let number: Int
    let pressed: Bool
    var showsNumber = true
    let onChange: (Bool) -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radius)
            .fill(pressed ? Theme.accent : Theme.enamelHigh)
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.hairline, lineWidth: 1))
            .overlay(
                VStack(spacing: 2) {
                    Text(label).font(.fether(.headline, size: 17, weight: .semibold))
                        .foregroundStyle(pressed ? Theme.onAccent : Theme.porcelain)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    if showsNumber { Text("\(number)").font(.fetherCaption.monospacedDigit())
                        .foregroundStyle(pressed ? Theme.onAccent.opacity(0.7) : Theme.porcelainDim) }
                }
                .padding(4)
            )
            .frame(minWidth: Theme.minTouch, maxWidth: .infinity, minHeight: Theme.minTouch, maxHeight: .infinity)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.06), value: pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressed { onChange(true) } }
                    .onEnded { _ in onChange(false) }
            )
            .accessibilityLabel("Button \(number), \(label)")
            .accessibilityAddTraits(.isButton)
    }
}

/// Shown instead of the touch controls while a controller drives: live view of
/// the values being sent, so the driver can confirm the mapping.
struct GamepadPanel: View {
    @Environment(AppModel.self) private var model
    /// Raw axes and buttons. False shows the quiet driving state.
    let verifying: Bool
    let onVerify: () -> Void

    var body: some View {
        if verifying { diagnostic } else { driving }
    }

    private var driving: some View {
        VStack(spacing: Theme.gap) {
            if let pad = model.gamepads.active {
                Label(pad.name, systemImage: "gamecontroller.fill")
                    .font(.fetherTitle).foregroundStyle(Theme.porcelain)
                if let level = pad.batteryLevel, level > 0 {
                    Text(pad.charging ? "Charging · \(Int(level * 100))%" : "Battery \(Int(level * 100))%")
                        .font(.fetherLabel).foregroundStyle(Theme.porcelainDim)
                }
            }
            Text("Driving with the controller")
                .font(.fetherBody).foregroundStyle(Theme.porcelainDim)
            Button("Verify mapping", action: onVerify)
                .buttonStyle(FetherButtonStyle(fill: Theme.enamelHigh, ink: Theme.porcelain, stroke: Theme.hairline))
                .frame(width: 200)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var diagnostic: some View {
        // Controller input does not flow through SwiftUI state, so redraw at display rate.
        TimelineView(.animation) { _ in
            panel(model.gamepads.snapshot(deadZone: model.layout.deadZone)
                  ?? .zero(buttonCount: 12, source: .gamepad))
        }
    }

    private func panel(_ snapshot: InputSnapshot) -> some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                if let pad = model.gamepads.active {
                    Label(pad.name, systemImage: "gamecontroller.fill").font(.fetherTitle).foregroundStyle(Theme.porcelain)
                    Text(pad.category).font(.fetherBody).foregroundStyle(Theme.porcelainDim)
                    if let level = pad.batteryLevel, level > 0 {
                        Text(pad.charging ? "Charging · \(Int(level * 100))%" : "Battery \(Int(level * 100))%")
                            .font(.fetherLabel).foregroundStyle(Theme.porcelainDim)
                    }
                }
                HStack(spacing: 20) {
                    AxisDot(x: snapshot.axes[0], y: snapshot.axes[1], label: "Left")
                    AxisDot(x: snapshot.axes[2], y: snapshot.axes[3], label: "Right")
                }
                Text(snapshot.pov < 0 ? "D-pad (POV): released" : "D-pad (POV): \(snapshot.pov)°")
                    .font(.fetherCaption.monospacedDigit())
                    .foregroundStyle(snapshot.pov < 0 ? Theme.porcelainDim : Theme.accent)
            }
            let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(0..<12, id: \.self) { i in
                    let on = i < snapshot.buttons.count && snapshot.buttons[i]
                    Text("\(i + 1) · \(GamepadManager.buttonNames[i])")
                        .font(.fetherCaption.monospacedDigit())
                        .foregroundStyle(on ? Theme.onAccent : Theme.porcelain)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(on ? Theme.accent : Theme.enamelHigh,
                                    in: RoundedRectangle(cornerRadius: Theme.radius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius)
                            .stroke(Theme.hairline, lineWidth: 1))
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AxisDot: View {
    let x: Double
    let y: Double
    let label: String

    var body: some View {
        VStack {
            ZStack {
                Circle().stroke(Theme.porcelain.opacity(0.4), lineWidth: 1)
                Circle().fill(Theme.accent)
                    .frame(width: 14, height: 14)
                    .offset(x: x * 40, y: y * 40)
            }
            .frame(width: 92, height: 92)
            Text(String(format: "%@  %.2f, %.2f", label, x, y)).font(.fetherCaption.monospacedDigit())
                .foregroundStyle(Theme.porcelain)
        }
    }
}
