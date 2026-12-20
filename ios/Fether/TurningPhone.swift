import SwiftUI

/// Step 4's picture: a phone turns a quarter to the right into the controller, then two thumbs
/// come up onto the sticks and nudge them, like the "hold it like this" card of touch-controller games.
/// Loops; Reduce Motion shows the landed frame.
struct TurningPhone: View {
    let animate: Bool
    /// When the loop starts, so the first thing seen is the phone upright.
    @State private var start = Date.now

    /// Seconds per loop.
    private static let period = 4.2

    static let size = CGSize(width: 260, height: 250)

    var body: some View {
        Group {
            if animate {
                TimelineView(.animation) { ctx in
                    let t = max(0, ctx.date.timeIntervalSince(start))
                        .truncatingRemainder(dividingBy: Self.period) / Self.period
                    ThumbsFrame(t: t)
                        // Fade in and out so the jump back to upright happens unseen.
                        .opacity(t > 0.9 ? max(0, 1 - (t - 0.9) * 10) : min(1, t * 14))
                }
            } else {
                ThumbsFrame(t: 0.86)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear { start = .now }
        .accessibilityHidden(true)
    }
}

// MARK: - Frames

/// One frame at loop time t in 0..<1.
private struct ThumbsFrame: View {
    let t: Double

    var body: some View {
        let turn = ramp(t, 0.12, 0.36)
        let pad = ramp(t, 0.36, 0.46)
        let reach = easeOutCubic(ramp(t, 0.46, 0.64))
        let grip = ramp(t, 0.62, 0.68)
        // A small push on both sticks once they're held.
        let nudge = sin(.pi * 2 * ramp(t, 0.70, 0.86)) * 3.5
        return ZStack {
            Phone(lit: pad) {
                ZStack {
                    MiniPanel().opacity(1 - pad)
                    MiniPad(knobs: grip, push: (CGSize(width: 0, height: -nudge), CGSize(width: -nudge, height: 0)))
                        .sideways()
                        .opacity(pad)
                }
            }
            .rotationEffect(.degrees(90 * easeInOut(turn)))
            // Stick centers in the landed phone, from MiniPad's layout.
            Thumb(lean: 28, reach: reach)
                .offset(x: MiniPad.leftStick.x, y: MiniPad.leftStick.y - nudge)
            Thumb(lean: -28, reach: reach)
                .offset(x: MiniPad.rightStick.x - nudge, y: MiniPad.rightStick.y)
        }
    }
}

// MARK: - Pieces

/// A phone outline, upright, 92 × 180, with a Dynamic Island and a screen.
private struct Phone<Screen: View>: View {
    /// 0 is the muted outline, 1 the bright one used once it has landed.
    var lit: Double
    @ViewBuilder var screen: Screen

    var body: some View {
        let body = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack {
            body.fill(Theme.enamel)
            screen
                .frame(width: 80, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            body.stroke(Theme.outline, lineWidth: 2)
            body.stroke(Theme.porcelain, lineWidth: 2).opacity(lit)
            Capsule()
                .fill(Theme.outline)
                .frame(width: 22, height: 5)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 9)
        }
        .frame(width: 92, height: 180)
    }
}

/// The portrait panel in miniature: a title, a few rows, the enable button, a tab bar.
private struct MiniPanel: View {
    var body: some View {
        Canvas { ctx, _ in
            func box(_ r: CGRect, _ c: Color, _ radius: CGFloat = 3) {
                ctx.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(c))
            }
            box(CGRect(x: 8, y: 24, width: 34, height: 5), Theme.porcelainDim, 2)
            for y in [38.0, 58, 78] { box(CGRect(x: 8, y: y, width: 64, height: 14), Theme.enamelHigh) }
            box(CGRect(x: 8, y: 104, width: 64, height: 20), Theme.hairline, 4)
            for (i, x) in [22.0, 40, 58].enumerated() {
                let dot = CGRect(x: x - 2.5, y: 150, width: 5, height: 5)
                ctx.fill(Path(ellipseIn: dot), with: .color(i == 0 ? Theme.porcelain : Theme.outline))
            }
        }
    }
}

/// The controller in miniature, laid out like GamepadView's 2700 × 1200 canvas in a 168 × 80 screen.
private struct MiniPad: View {
    /// How bright the stick knobs are (thumbs on them).
    var knobs: Double = 0
    /// How far each knob is pushed off center.
    var push: (CGSize, CGSize) = (.zero, .zero)

    private static let s: CGFloat = 0.06
    private static let origin = CGPoint(x: 3, y: 4)
    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + x * s, y: origin.y + y * s)
    }
    private static func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(origin: p(x, y), size: CGSize(width: w * s, height: h * s))
    }
    private static let sticks = [r(632.4, 521.6, 638.4, 638.4), r(1351.1, 521.6, 638.4, 638.4)]

    /// Stick centers relative to the middle of the landed phone, for things drawn over it.
    static let leftStick = CGPoint(x: sticks[0].midX - 84, y: sticks[0].midY - 40)
    static let rightStick = CGPoint(x: sticks[1].midX - 84, y: sticks[1].midY - 40)

    var body: some View {
        Canvas { ctx, _ in
            let line = GraphicsContext.Shading.color(Theme.porcelainDim)
            // D-pad.
            let c = Self.p(343, 360)
            let arm: CGFloat = 17, half: CGFloat = 5.5
            var plus = Path()
            plus.addRoundedRect(in: CGRect(x: c.x - arm, y: c.y - half, width: arm * 2, height: half * 2),
                                cornerSize: CGSize(width: 2, height: 2))
            plus.addRoundedRect(in: CGRect(x: c.x - half, y: c.y - arm, width: half * 2, height: arm * 2),
                                cornerSize: CGSize(width: 2, height: 2))
            ctx.fill(plus, with: .color(Theme.enamelHigh))
            // Shoulders.
            for (x, y) in [(743.2, 46.6), (743.2, 268.5), (1351.1, 46.6), (1351.1, 268.5)] {
                ctx.fill(Path(roundedRect: Self.r(x, y, 527.7, 183.8), cornerRadius: 3), with: .color(Theme.enamelHigh))
            }
            // Sticks.
            for (i, pad) in Self.sticks.enumerated() {
                ctx.stroke(Path(roundedRect: pad, cornerRadius: 5), with: line, lineWidth: 1)
                let off = i == 0 ? push.0 : push.1
                let knob = CGRect(x: pad.midX - 7 + off.width, y: pad.midY - 7 + off.height, width: 14, height: 14)
                ctx.fill(Path(ellipseIn: knob), with: .color(Theme.hairline))
                ctx.fill(Path(ellipseIn: knob), with: .color(Theme.porcelain.opacity(knobs)))
            }
            // Face buttons.
            for (x, y) in [(2261.6, 157.9), (2059.2, 360.4), (2464.1, 360.4), (2261.6, 562.8)] {
                let r: CGFloat = 111.7
                ctx.stroke(Path(ellipseIn: Self.r(x - r, y - r, r * 2, r * 2)), with: line, lineWidth: 1)
            }
        }
    }
}

private extension View {
    /// Lays a 168 × 80 landscape view into the 80 × 168 upright screen so it reads upright once the phone turns right.
    func sideways() -> some View {
        frame(width: 168, height: 80)
            .rotationEffect(.degrees(-90))
            .frame(width: 80, height: 168)
    }
}

/// A thumb seen from above, tip up, leaning `lean` degrees clockwise. Its pad lands on the origin.
private struct Thumb: View {
    let lean: Double
    /// 0 is out of sight below, 1 is on the stick.
    let reach: Double

    private static let length: CGFloat = 78
    private static let width: CGFloat = 26

    var body: some View {
        let a = lean * .pi / 180
        // Unit vector from the tip back toward the hand.
        let back = CGSize(width: -sin(a), height: cos(a))
        // The pad sits a little below the tip; slide in from further back along the thumb.
        let along: CGFloat = Self.length / 2 - 11 + (1 - CGFloat(reach)) * 46
        ZStack(alignment: .top) {
            Capsule().fill(Theme.porcelainDim)
            Capsule().stroke(Theme.enamel, lineWidth: 3)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.porcelain.opacity(0.45))
                .frame(width: 14, height: 16)
                .padding(.top, 5)
        }
        .frame(width: Self.width, height: Self.length)
        .rotationEffect(.degrees(lean))
        .offset(x: back.width * along, y: back.height * along)
        .opacity(min(1, reach * 2.5))
    }
}

// MARK: - Timing

private func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
private func easeInOut(_ p: Double) -> Double { p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
private func easeOutCubic(_ p: Double) -> Double { 1 - pow(1 - p, 3) }
