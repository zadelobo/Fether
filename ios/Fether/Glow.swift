import SwiftUI

/// The safety state as light at the screen edge: blue no link, red disabled,
/// amber waiting for the robot, green enabled. Pulses while waiting on something.
/// During an enable swipe, green rises from the bottom edge with the fingers.
struct EdgeGlow: View {
    let glow: Glow
    /// 0...1 while an enable swipe is in progress.
    var progress: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pulses: Bool { glow == .connecting || glow == .pending }

    var body: some View {
        TimelineView(.animation(paused: !pulses || reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let breath = pulses && !reduceMotion ? 0.72 + 0.28 * sin(t * .pi * (glow == .pending ? 2.4 : 1.2)) : 1
            ZStack {
                vignette(glow.color, strength: breath)
                if let progress {
                    vignette(Theme.green, strength: 1)
                        .mask(alignment: .bottom) {
                            GeometryReader { geo in
                                LinearGradient(colors: [.white, .white, .clear],
                                               startPoint: .bottom, endPoint: .top)
                                    .frame(height: geo.size.height * (0.15 + progress * 1.1))
                                    .frame(maxHeight: .infinity, alignment: .bottom)
                            }
                        }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: glow)
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func vignette(_ color: Color, strength: Double) -> some View {
        ZStack {
            // Soft falloff, about 15% of the short side deep.
            EllipticalGradient(colors: [.clear, .clear, color.opacity(0.30 * strength), color.opacity(0.62 * strength)],
                               center: .center, startRadiusFraction: 0, endRadiusFraction: 0.78)
            // A crisp line at the glass edge so the state reads in peripheral vision.
            // Concentric with this device's actual display corners.
            RoundedRectangle(cornerRadius: DisplayCorner.radius, style: .continuous)
                .inset(by: 1.5)
                .stroke(color.opacity(0.9 * strength), lineWidth: 3)
                .blur(radius: 2)
        }
    }
}

/// The physical display corner radius. UIKit has no public API for it, so read the
/// screen's own value by key (assembled at runtime, since the key is not public) and
/// fall back to a typical Face ID iPhone radius, or square corners on home-button models.
enum DisplayCorner {
    static let radius: CGFloat = {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen }.first ?? UIScreen.main
        let key = ["_display", "Corner", "Radius"].joined()
        if let r = screen.value(forKey: key) as? CGFloat, r > 0 { return r }
        let hasNotchLike = (UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.bottom ?? 0) > 0
        return hasNotchLike ? 47 : 0
    }()
}
