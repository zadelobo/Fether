import SwiftUI

/// Graphite Instrument: graphite ground, hairline outlines, Geist for words and
/// Geist Mono for anything measured. Controls are drawn, not filled; pressing
/// floods them with ink. Color is reserved for state, so on the controller the
/// enable glow is the only color on screen.
enum Theme {
    // Ground
    static let enamel = Color(red: 0.055, green: 0.063, blue: 0.075)       // #0E1013
    static let enamelRaised = Color(red: 0.082, green: 0.094, blue: 0.114) // #15181D
    static let enamelHigh = Color(red: 0.110, green: 0.125, blue: 0.149)   // #1C2026

    // Ink
    static let porcelain = Color(red: 0.910, green: 0.918, blue: 0.929)    // #E8EAED
    static let porcelainDim = Color(red: 0.545, green: 0.573, blue: 0.612) // #8B929C, 6:1 on ground
    static let hairline = Color.white.opacity(0.14)
    /// Control outlines: brighter than a rule so shapes read under gym lights.
    static let outline = Color.white.opacity(0.30)

    /// The one interaction color: inverted ink. Pressed and selected things flip to it.
    static let accent = Color(red: 0.957, green: 0.961, blue: 0.969)       // #F4F5F7
    static let onAccent = enamel

    // State inks (only for state)
    static let green = Color(red: 0.239, green: 0.859, blue: 0.518)        // enabled
    static let amber = Color(red: 0.949, green: 0.694, blue: 0.204)        // pending / waiting
    static let scarlet = Color(red: 1.000, green: 0.353, blue: 0.322)      // disabled / fault
    static let blue = Color(red: 0.333, green: 0.584, blue: 1.000)         // no link

    static let radius: CGFloat = 6
    static let gap: CGFloat = 12
    static let minTouch: CGFloat = 44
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
    static let fetherDisplay = Font.fetherMono(.title, size: 28, weight: .bold)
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
            FetherMark().frame(width: 26, height: 26)
            Text("fether")
                .font(.fetherMono(.title3, size: 19, weight: .semibold))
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
}

struct StationMark: View {
    let state: StationState
    var size: CGFloat = 14
    var color: Color?

    var body: some View {
        let ink = color ?? state.color
        ZStack {
            let box = RoundedRectangle(cornerRadius: 2)
            switch state {
            case .holds:
                box.fill(ink)
            case .waiting, .idle:
                box.stroke(ink, lineWidth: 2)
            case .fault:
                box.stroke(ink, lineWidth: 2)
                Path { p in
                    let m = size * 0.3
                    p.move(to: CGPoint(x: m, y: m)); p.addLine(to: CGPoint(x: size - m, y: size - m))
                    p.move(to: CGPoint(x: size - m, y: m)); p.addLine(to: CGPoint(x: m, y: size - m))
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .butt))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: Panel building blocks

/// A section title in the mono caption voice.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.fetherMono(.caption, size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.porcelainDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A raised, outlined block that groups rows on the panel.
struct Plate<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.enamelRaised, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.hairline, lineWidth: 1))
    }
}

/// A rule between rows inside a Plate.
struct Rule: View {
    var body: some View {
        Theme.hairline.frame(height: 1)
    }
}

/// Label on the left, measured value on the right.
struct ReadoutRow<Trailing: View>: View {
    let label: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.gap) {
            Text(label).font(.fetherLabel).foregroundStyle(Theme.porcelainDim)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Theme.minTouch)
        .accessibilityElement(children: .combine)
    }
}

/// Square-cornered ink switch. Selected fills with ink; no system blue.
struct InkToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: Theme.gap) {
                Text(title).font(.fetherBody).foregroundStyle(Theme.porcelain)
                Spacer(minLength: 8)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isOn ? Theme.accent : Theme.enamelHigh)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.outline, lineWidth: 1))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(isOn ? Theme.onAccent : Theme.porcelainDim)
                        .frame(width: 18, height: 18)
                        .padding(4)
                }
                .frame(width: 48, height: 26)
                .animation(.snappy(duration: 0.15), value: isOn)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// Outlined action button; flips to ink while pressed.
struct InkButtonStyle: ButtonStyle {
    var height: CGFloat = Theme.minTouch

    func makeBody(configuration: Configuration) -> some View {
        InkButtonBody(configuration: configuration, height: height)
    }

    private struct InkButtonBody: View {
        let configuration: Configuration
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .font(.fetherAction)
                .foregroundStyle(pressed ? Theme.onAccent : Theme.porcelain)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 14)
                .frame(minHeight: height)
                .background(pressed ? Theme.accent : Theme.enamelHigh, in: RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
    }
}

/// A row of mutually exclusive choices, drawn like the controls: outlined, ink when selected.
struct InkSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var height: CGFloat = Theme.minTouch

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                let selected = option.value == selection
                if i > 0 { Theme.outline.frame(width: 1) }
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(.fetherAction)
                        .foregroundStyle(selected ? Theme.onAccent : Theme.porcelain)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background(selected ? Theme.accent : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Theme.enamelHigh)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
    }
}
