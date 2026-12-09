import SwiftUI

/// Fether looks like a dev tool: graphite ground, hairline rules, square corners,
/// Geist for words and Geist Mono for anything measured. Color is reserved for state.
enum Theme {
    // Ground
    static let enamel = Color(red: 0.055, green: 0.063, blue: 0.075)       // #0E1013
    static let enamelRaised = Color(red: 0.082, green: 0.094, blue: 0.114) // #15181D
    static let enamelHigh = Color(red: 0.110, green: 0.125, blue: 0.149)   // #1C2026

    // Ink
    static let porcelain = Color(red: 0.910, green: 0.918, blue: 0.929)    // #E8EAED
    static let porcelainDim = Color(red: 0.545, green: 0.573, blue: 0.612) // #8B929C, 6:1 on ground
    static let hairline = Color.white.opacity(0.14)

    /// The one interaction color: inverted ink. Pressed and selected things flip to it.
    static let accent = Color(red: 0.957, green: 0.961, blue: 0.969)       // #F4F5F7
    static let onAccent = enamel

    // State inks (only for state)
    static let green = Color(red: 0.239, green: 0.859, blue: 0.518)        // live
    static let amber = Color(red: 0.949, green: 0.694, blue: 0.204)        // waiting
    static let scarlet = Color(red: 1.000, green: 0.353, blue: 0.322)      // fault
    static let scarletText = scarlet
    static let scarletFill = Color(red: 0.788, green: 0.188, blue: 0.173)  // #C9302C, 5.3:1 with white

    static let radius: CGFloat = 4
    /// One gap between every sibling control and panel.
    static let gap: CGFloat = 12
    /// Smallest touch target on any control.
    static let minTouch: CGFloat = 44
    /// Screen-edge insets for the drive screen.
    static let edge: CGFloat = 12
    static let edgeTop: CGFloat = 14
    static let edgeBottom: CGFloat = 8
    /// Command row height: Enable is the largest control.
    static let enableHeight: CGFloat = 52
    /// Width of the center column (button grid, Enable) so the top row and panels share columns.
    static let centerWidth: CGFloat = 340
}

extension Font {
    /// Geist for words.
    static func fether(_ style: Font.TextStyle, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("Geist-\(face(weight))", size: size, relativeTo: style)
    }

    /// Geist Mono for anything measured: status, hosts, numbers, labels.
    static func fetherMono(_ style: Font.TextStyle, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("GeistMono-\(face(weight))", size: size, relativeTo: style)
    }

    private static func face(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light: return "Light"
        case .medium: return "Medium"
        case .semibold: return "SemiBold"
        case .bold: return "Bold"
        case .heavy, .black: return "ExtraBold"
        default: return "Regular"
        }
    }

    static let fetherCaption = Font.fetherMono(.caption, size: 12, weight: .medium)
    static let fetherLabel = Font.fether(.footnote, size: 14, weight: .medium)
    static let fetherBody = Font.fether(.body, size: 17)
    static let fetherAction = Font.fetherMono(.subheadline, size: 14, weight: .semibold)
    static let fetherTitle = Font.fether(.title3, size: 20, weight: .semibold)
}

/// The Fether mark: a quill anchored by a ring (the tether), barbs that bend at
/// right angles like routed traces. One ink. Same geometry as the app icon.
struct FetherMark: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 100
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            for (x, y, l) in [(42, 58, 14), (54, 46, 20), (66, 34, 14)] as [(CGFloat, CGFloat, CGFloat)] {
                var p = Path()
                p.move(to: pt(x, y - l))
                p.addLine(to: pt(x, y))
                p.addLine(to: pt(x + l, y))
                ctx.stroke(p, with: .color(Theme.porcelain),
                           style: StrokeStyle(lineWidth: 5 * s, lineCap: .butt, lineJoin: .miter))
            }
            var quill = Path()
            quill.move(to: pt(30, 70))
            quill.addLine(to: pt(78, 22))
            ctx.stroke(quill, with: .color(Theme.green), style: StrokeStyle(lineWidth: 5 * s, lineCap: .butt))
            let ring = Path(ellipseIn: CGRect(x: (22 - 6) * s, y: (78 - 6) * s, width: 12 * s, height: 12 * s))
            ctx.stroke(ring, with: .color(Theme.porcelain), lineWidth: 4 * s)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct FetherWordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            FetherMark().frame(width: 30, height: 30)
            Text("fether")
                .font(.fetherMono(.title3, size: 20, weight: .semibold))
                .foregroundStyle(Theme.porcelain)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fether")
    }
}

/// State drawn as a mark in a fixed cell, so it never rests on color alone:
/// filled holds, hollow is waiting, crossed is a fault.
enum StationState: Equatable {
    case holds, waiting, fault, idle

    var color: Color {
        switch self {
        case .holds: return Theme.green
        case .waiting: return Theme.amber
        case .fault: return Theme.scarlet
        case .idle: return Theme.porcelainDim
        }
    }

    var textColor: Color { color }
}

struct StationMark: View {
    let state: StationState
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            let box = RoundedRectangle(cornerRadius: 2)
            switch state {
            case .holds:
                box.fill(state.color)
            case .waiting, .idle:
                box.stroke(state.color, lineWidth: 2)
            case .fault:
                box.stroke(state.color, lineWidth: 2)
                Path { p in
                    let m = size * 0.3
                    p.move(to: CGPoint(x: m, y: m)); p.addLine(to: CGPoint(x: size - m, y: size - m))
                    p.move(to: CGPoint(x: size - m, y: m)); p.addLine(to: CGPoint(x: m, y: size - m))
                }
                .stroke(state.color, style: StrokeStyle(lineWidth: 2, lineCap: .butt))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: Sheets

extension View {
    /// Settings and Log: same ground, rules, type and ink as the drive screen.
    /// Flat rows between hairlines, no grouped-card corners, no system blue.
    func fetherList() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.enamel)
            .listRowBackground(Theme.enamelRaised)
            .listRowSeparatorTint(Theme.hairline)
            .font(.fetherBody)
            .foregroundStyle(Theme.porcelain)
            .tint(Theme.accent)
            .toolbarBackground(Theme.enamel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

/// Section title in the app's mono caption voice.
struct SheetHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.fetherCaption)
            .foregroundStyle(Theme.porcelainDim)
            .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 4, trailing: 16))
    }
}

struct SheetFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.fether(.footnote, size: 13))
            .foregroundStyle(Theme.porcelainDim)
    }
}

/// The selected marker: ink, not blue. Color stays reserved for state.
struct SelectedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Selected")
    }
}
