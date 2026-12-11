import SwiftUI
import UIKit

/// The Fether gamepad, laid out on the design canvas of the horizontal mock
/// (2622 × 1206 units) and scaled uniformly to fit. The same view draws touch
/// input (interactive) and mirrors a physical controller (read-only).
struct GamepadView<Leading: View, Trailing: View>: View {
    let state: PadState
    /// Nil draws a read-only mirror.
    var input: PadInput?
    /// Fills the blank area under the D-pad.
    @ViewBuilder var leading: Leading
    /// Fills the blank area under the face buttons.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        GeometryReader { geo in
            let m = CanvasMap(size: geo.size)
            let s = m.scale
            ZStack {
                // D-pad: center (343, 360), arms 184 wide, 281 long.
                ForEach(DPadDirection.allCases, id: \.self) { d in
                    DPadKey(direction: d, pressed: state.dpad.contains(d), input: input, scale: s)
                        .placed(DPadArm.rect(d), m)
                }
                // Shoulder pills, aligned to the inner edges of the stick pads.
                ForEach([(PadButton.l2, 743.2, 46.6), (.l1, 743.2, 268.5),
                         (.r2, 1351.1, 46.6), (.r1, 1351.1, 268.5)], id: \.0) { b, x, y in
                    Pill(button: b, pressed: state.isPressed(b), input: input, scale: s)
                        .placed(CGRect(x: x, y: y, width: 527.7, height: 183.8), m)
                }
                // Stick pads, 638 square.
                StickPad(value: state.left, left: true, input: input, scale: s)
                    .placed(CGRect(x: 632.4, y: 521.6, width: 638.4, height: 638.4), m)
                StickPad(value: state.right, left: false, input: input, scale: s)
                    .placed(CGRect(x: 1351.1, y: 521.6, width: 638.4, height: 638.4), m)
                // Face buttons, radius 111.7.
                ForEach([(PadButton.y, 2261.6, 157.9), (.x, 2059.2, 360.4),
                         (.b, 2464.1, 360.4), (.a, 2261.6, 562.8)], id: \.0) { b, cx, cy in
                    FaceKey(button: b, pressed: state.isPressed(b), input: input, scale: s)
                        .placed(CGRect(x: cx - 111.7, y: cy - 111.7, width: 223.4, height: 223.4), m)
                }
                leading
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .placed(CGRect(x: 40, y: 720, width: 560, height: 440), m)
                trailing
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .placed(CGRect(x: 2022, y: 720, width: 560, height: 440), m)
            }
        }
    }
}

extension GamepadView where Leading == EmptyView, Trailing == EmptyView {
    init(state: PadState, input: PadInput? = nil) {
        self.init(state: state, input: input, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// Maps the mock's design canvas onto a view, uniformly scaled and centered.
struct CanvasMap {
    static let canvas = CGSize(width: 2622, height: 1206)
    let scale: CGFloat
    let origin: CGPoint

    init(size: CGSize) {
        scale = min(size.width / Self.canvas.width, size.height / Self.canvas.height)
        origin = CGPoint(x: (size.width - Self.canvas.width * scale) / 2,
                         y: (size.height - Self.canvas.height * scale) / 2)
    }
}

private extension View {
    func placed(_ r: CGRect, _ m: CanvasMap) -> some View {
        frame(width: r.width * m.scale, height: r.height * m.scale)
            .position(x: m.origin.x + r.midX * m.scale, y: m.origin.y + r.midY * m.scale)
    }
}

/// Where touch on the pad goes. Separate from the model so the mirror stays read-only.
struct PadInput {
    let button: (PadButton, Bool) -> Void
    let dpad: (DPadDirection, Bool) -> Void
    let stick: (Bool, CGPoint) -> Void
    let engage: () -> Void
}

// MARK: Shared drawing

/// Outline at rest; floods with ink when pressed.
private struct KeyFace<S: Shape>: View {
    let shape: S
    let pressed: Bool
    let scale: CGFloat

    var body: some View {
        shape.fill(pressed ? Theme.accent : Theme.enamelRaised.opacity(0.72))
            .overlay(shape.stroke(pressed ? Theme.accent : Theme.outline, lineWidth: 1.5))
            .shadow(color: pressed ? Theme.accent.opacity(0.35) : .clear, radius: 18 * scale)
    }
}

private extension View {
    /// Press while any finger is down on this control; release when the last one lifts.
    func pressable(_ input: PadInput?, _ change: @escaping (Bool) -> Void) -> some View {
        modifier(Pressable(enabled: input != nil, change: change))
    }
}

/// Buttons read raw UIKit touches instead of a SwiftUI gesture. A `DragGesture` reports
/// through `@GestureState` and `onChange`, which lands a frame or more after the finger;
/// `touchesBegan` fires the moment the touch is delivered, so the key floods and the
/// haptic fires in the same frame.
private struct Pressable: ViewModifier {
    let enabled: Bool
    let change: (Bool) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.overlay(TouchZone(change: change))
        } else {
            content
        }
    }
}

private struct TouchZone: UIViewRepresentable {
    let change: (Bool) -> Void

    func makeUIView(context: Context) -> ZoneView {
        let v = ZoneView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.isExclusiveTouch = false
        return v
    }

    func updateUIView(_ view: ZoneView, context: Context) { view.change = change }

    static func dismantleUIView(_ view: ZoneView, coordinator: ()) { view.releaseAll() }

    final class ZoneView: UIView {
        var change: (Bool) -> Void = { _ in }
        private var down = Set<ObjectIdentifier>()

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            let wasUp = down.isEmpty
            for t in touches { down.insert(ObjectIdentifier(t)) }
            if wasUp, !down.isEmpty { change(true) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
        // A cancelled touch (system gesture, interruption) releases too, so nothing sticks.
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { releaseAll() }
        }

        func releaseAll() {
            guard !down.isEmpty else { return }
            down = []
            change(false)
        }

        private func lift(_ touches: Set<UITouch>) {
            guard !down.isEmpty else { return }
            for t in touches { down.remove(ObjectIdentifier(t)) }
            if down.isEmpty { change(false) }
        }
    }
}

// MARK: Controls

struct DPadArm: Shape {
    let direction: DPadDirection

    /// Arm bounds on the canvas. The point aims at the center (343, 360) with a 22-unit gap.
    static func rect(_ d: DPadDirection) -> CGRect {
        let c = CGPoint(x: 343.0, y: 360.4), w = 183.8, l = 281.3, gap = 21.6
        switch d {
        case .up: return CGRect(x: c.x - w / 2, y: c.y - gap - l, width: w, height: l)
        case .down: return CGRect(x: c.x - w / 2, y: c.y + gap, width: w, height: l)
        case .left: return CGRect(x: c.x - gap - l, y: c.y - w / 2, width: l, height: w)
        case .right: return CGRect(x: c.x + gap, y: c.y - w / 2, width: l, height: w)
        }
    }

    func path(in r: CGRect) -> Path {
        // A rectangle with a 45° point toward the center.
        var p = Path()
        switch direction {
        case .up:
            let tip = r.height - r.width / 2
            p.addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                        CGPoint(x: r.maxX, y: r.minY + tip), CGPoint(x: r.midX, y: r.maxY),
                        CGPoint(x: r.minX, y: r.minY + tip)])
        case .down:
            let tip = r.width / 2
            p.addLines([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + tip),
                        CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY),
                        CGPoint(x: r.minX, y: r.minY + tip)])
        case .left:
            let tip = r.width - r.height / 2
            p.addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + tip, y: r.minY),
                        CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.minX + tip, y: r.maxY),
                        CGPoint(x: r.minX, y: r.maxY)])
        case .right:
            let tip = r.height / 2
            p.addLines([CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.minX + tip, y: r.minY),
                        CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                        CGPoint(x: r.minX + tip, y: r.maxY)])
        }
        p.closeSubpath()
        return p
    }
}

private struct DPadKey: View {
    let direction: DPadDirection
    let pressed: Bool
    let input: PadInput?
    let scale: CGFloat

    var body: some View {
        KeyFace(shape: DPadArm(direction: direction), pressed: pressed, scale: scale)
            .pressable(input) { input?.dpad(direction, $0) }
            .accessibilityElement()
            .accessibilityLabel("D-pad \(direction.rawValue)")
            .accessibilityAddTraits(.isButton)
    }
}

private struct Pill: View {
    let button: PadButton
    let pressed: Bool
    let input: PadInput?
    let scale: CGFloat

    var body: some View {
        KeyFace(shape: Capsule(), pressed: pressed, scale: scale)
            .overlay(
                Text(button.label)
                    .font(.fetherMono(.headline, size: max(13, 64 * scale), weight: .semibold))
                    .foregroundStyle(pressed ? Theme.onAccent : Theme.porcelain)
            )
            .pressable(input) { input?.button(button, $0) }
            .accessibilityElement()
            .accessibilityLabel(button.label)
            .accessibilityAddTraits(.isButton)
    }
}

private struct FaceKey: View {
    let button: PadButton
    let pressed: Bool
    let input: PadInput?
    let scale: CGFloat

    var body: some View {
        KeyFace(shape: Circle(), pressed: pressed, scale: scale)
            .overlay(
                Text(button.label)
                    .font(.fetherMono(.headline, size: max(13, 72 * scale), weight: .semibold))
                    .foregroundStyle(pressed ? Theme.onAccent : Theme.porcelainDim)
            )
            .pressable(input) { input?.button(button, $0) }
            .accessibilityElement()
            .accessibilityLabel("Button \(button.label)")
            .accessibilityAddTraits(.isButton)
    }
}

/// A square touch zone. Where the thumb lands becomes neutral and the knob follows it;
/// on release the knob returns to the center. The mirror draws the knob from the center.
private struct StickPad: View {
    let value: CGPoint
    let left: Bool
    let input: PadInput?
    let scale: CGFloat

    @GestureState private var origin: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            let knob = side * 0.403             // 257.6 of 638.4 in the mock
            let travel = side * 0.30            // full deflection distance
            let rest = CGPoint(x: side / 2, y: side / 2)
            let center = origin ?? rest
            let engaged = origin != nil || value != .zero
            let shape = RoundedRectangle(cornerRadius: side * 0.1667, style: .continuous)
            ZStack {
                KeyFace(shape: shape, pressed: false, scale: scale)
                // Neutral ring and travel limit.
                Circle()
                    .stroke(Theme.hairline, lineWidth: 1)
                    .frame(width: travel * 2 + knob, height: travel * 2 + knob)
                    .position(center)
                    .opacity(engaged ? 1 : 0.5)
                Circle()
                    .fill(engaged ? Theme.accent : Theme.enamelHigh)
                    .overlay(Circle().stroke(engaged ? Theme.accent : Theme.outline, lineWidth: 1.5))
                    .frame(width: knob, height: knob)
                    .position(x: center.x + value.x * travel, y: center.y - value.y * travel)
                    // Only touch gets the eased return to center. A mirrored hardware stick
                    // (input == nil) must track the real one frame-for-frame, so never smooth it.
                    .animation(input != nil && origin == nil && !reduceMotion ? .snappy(duration: 0.18) : nil, value: value)
            }
            .clipShape(shape)
            .contentShape(shape)
            .gesture(drag(travel: travel), including: input == nil ? .none : .all)
        }
        // @GestureState clears on cancel as well as on lift; never leave a stick deflected.
        .onChange(of: origin == nil) { _, released in if released { input?.stick(left, .zero) } }
        .accessibilityElement()
        .accessibilityLabel(left ? "Left stick" : "Right stick")
    }

    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($origin) { g, o, _ in
                if o == nil { o = g.startLocation }
            }
            .onChanged { g in
                if g.translation == .zero { input?.engage() }
                var dx = g.translation.width / travel
                var dy = -g.translation.height / travel
                let mag = (dx * dx + dy * dy).squareRoot()
                if mag > 1 { dx /= mag; dy /= mag }
                input?.stick(left, CGPoint(x: dx, y: dy))
            }
            .onEnded { _ in input?.stick(left, .zero) }
    }
}
