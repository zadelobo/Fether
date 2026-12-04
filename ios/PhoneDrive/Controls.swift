import SwiftUI
import PhoneDriveCore

/// Floating virtual stick: the base appears where the finger lands, the knob
/// follows within one radius, and the value springs to zero on release.
/// Value is unit-circle, up positive.
struct StickView: View {
    @Binding var value: CGPoint
    let label: String
    let onEngage: () -> Void

    @State private var origin: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) * 0.32
            let center = origin ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: 24)
                    .fill(Color.white.opacity(0.03))
                Circle()
                    .stroke(Color.white.opacity(origin == nil ? 0.15 : 0.35), lineWidth: 2)
                    .background(Circle().fill(Color.white.opacity(0.05)))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                Circle()
                    .fill(origin == nil ? Color.white.opacity(0.35) : Color.accentColor)
                    .frame(width: radius * 0.8, height: radius * 0.8)
                    .position(x: center.x + value.x * radius, y: center.y - value.y * radius)
                Text(label)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .position(x: 18, y: 18)
            }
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
    }
}

/// The layout's buttons in a grid. Button N in the grid is robot button N.
struct ButtonGrid: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let layout = model.layout
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: layout.columns)
        VStack {
            Spacer(minLength: 0)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(layout.buttons.enumerated()), id: \.element.id) { index, spec in
                    PadButton(label: spec.label, number: index + 1,
                              pressed: model.pressedButtons.contains(index)) { isDown in
                        model.setButton(index, pressed: isDown)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct PadButton: View {
    let label: String
    let number: Int
    let pressed: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(pressed ? Color.accentColor : Color.white.opacity(0.10))
            .overlay(
                VStack(spacing: 2) {
                    Text(label).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
                    Text("\(number)").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(4)
            )
            .frame(minHeight: 54)
            .scaleEffect(pressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.06), value: pressed)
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

    var body: some View {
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
                    Label(pad.name, systemImage: "gamecontroller.fill").font(.title3.weight(.semibold))
                    Text(pad.category).foregroundStyle(.secondary)
                    if let level = pad.batteryLevel, level > 0 {
                        Text(pad.charging ? "Charging · \(Int(level * 100))%" : "Battery \(Int(level * 100))%")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 20) {
                    AxisDot(x: snapshot.axes[0], y: snapshot.axes[1], label: "Left")
                    AxisDot(x: snapshot.axes[2], y: snapshot.axes[3], label: "Right")
                }
                Text("Axes 0–3: leftX, leftY, rightX, rightY (Y is negative when pushed forward)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(0..<12, id: \.self) { i in
                    let on = i < snapshot.buttons.count && snapshot.buttons[i]
                    Text("\(i + 1) · \(GamepadManager.buttonNames[i])")
                        .font(.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(on ? Color.accentColor : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8))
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
                Circle().stroke(Color.white.opacity(0.3), lineWidth: 2)
                Circle().fill(Color.accentColor).frame(width: 14, height: 14)
                    .offset(x: x * 40, y: y * 40)
            }
            .frame(width: 92, height: 92)
            Text(String(format: "%@  %.2f, %.2f", label, x, y)).font(.caption.monospacedDigit())
        }
    }
}
