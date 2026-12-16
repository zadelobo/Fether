import SwiftUI

/// Celsius palette (shared with the Celsius app): graphite drafting-paper ground,
/// hairline borders. IBM Plex Sans for words and IBM Plex Mono for anything measured.
/// Orange is brand only (the logo): in-app accents and highlights stay grayscale
/// or translucent. Signal hues (lime, gold, coral, blue) are reserved for state,
/// so on the controller the enable glow is the only state color on screen.
enum Theme {
    // Ground
    static let enamel = Color(red: 0.086, green: 0.094, blue: 0.114)       // #16181D darkBg
    static let enamelRaised = Color(red: 0.114, green: 0.125, blue: 0.149) // #1D2026 darkCard
    static let enamelHigh = Color(red: 0.149, green: 0.165, blue: 0.192)   // #262A31 darkElevated

    // Ink
    static let porcelain = Color(red: 0.910, green: 0.918, blue: 0.929)    // #E8EAED textPrimary
    static let porcelainDim = Color(red: 0.651, green: 0.678, blue: 0.722) // #A6ADB8 textSecondary
    static let hairline = Color(red: 0.212, green: 0.231, blue: 0.267)     // #363B44 darkBorder
    /// Control outlines: brighter than a rule so shapes read under gym lights.
    static let outline = Color(red: 0.510, green: 0.541, blue: 0.588)      // #828A96 textMuted

    /// The one interaction color: inverted ink (grayscale, never orange). Pressed and selected things fill with it.
    static let accent = Color(red: 0.957, green: 0.961, blue: 0.969)       // #F4F5F7
    static let onAccent = enamel

    // State inks (only for state)
    static let green = Color(red: 0.851, green: 0.867, blue: 0.573)        // #D9DD92 lime: enabled
    static let amber = Color(red: 1.000, green: 0.824, blue: 0.561)        // #FFD28F gold: pending / waiting
    static let scarlet = Color(red: 0.949, green: 0.475, blue: 0.420)      // #F2796B coral: disabled / fault
    static let blue = Color(red: 0.498, green: 0.710, blue: 0.902)         // #7FB5E6: no link

    static let radius: CGFloat = 6
    static let gap: CGFloat = 12
    static let minTouch: CGFloat = 44
}

extension View {
    /// For wide uppercase mono chrome (state words, keys, segments, tab and section labels):
    /// it follows Dynamic Type up to a ceiling, because these words must never wrap mid-word.
    /// Body, data and label text have no ceiling here and keep scaling.
    func fetherChromeType() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

extension Font {
    // IBM Plex, static files in Fonts/. Plex's PostScript names are irregular
    // (Sans Medium is "IBMPlexSans-Medm"); a wrong name silently falls back to SF.
    private static func sans(_ style: Font.TextStyle, _ size: CGFloat, _ weight: Font.Weight) -> Font {
        let face: String
        switch weight {
        case .semibold, .bold: face = "IBMPlexSans-SmBld"
        case .medium: face = "IBMPlexSans-Medm"
        default: face = "IBMPlexSans"
        }
        return .custom(face, size: size, relativeTo: style)
    }

    private static func mono(_ style: Font.TextStyle, _ size: CGFloat, _ weight: Font.Weight) -> Font {
        let face: String
        switch weight {
        case .bold, .heavy, .black: face = "IBMPlexMono-Bold"
        case .semibold: face = "IBMPlexMono-SemiBold"
        default: face = "IBMPlexMono-Medium"
        }
        return .custom(face, size: size, relativeTo: style)
    }

    // The type scale: nine roles, each one size and weight everywhere. Every role is
    // relative to a text style, so all of them follow the user's Dynamic Type setting.
    // Plex Sans for words, Plex Mono for anything measured or stated.
    /// Big state word (DISABLED, ENABLED).
    static let fetherDisplay = Font.mono(.title, 28, .bold)
    /// Mode word and the Enable / Disable keys.
    static let fetherTitle = Font.mono(.title2, 22, .bold)
    /// Row and empty-state titles.
    static let fetherHeadline = Font.sans(.headline, 17, .semibold)
    /// Settings rows and prose.
    static let fetherBody = Font.sans(.body, 17, .regular)
    /// Measured values: host, battery, link, log lines, entered text.
    static let fetherData = Font.mono(.subheadline, 15, .medium)
    /// Field labels and short descriptions.
    static let fetherLabel = Font.sans(.footnote, 14, .medium)
    /// Buttons, segments and status words.
    static let fetherAction = Font.mono(.subheadline, 15, .semibold)
    /// Status hints, errors and log rows.
    static let fetherCaption = Font.mono(.caption, 12, .medium)
    /// Section and tab labels (uppercase, tracked). 11 pt is the iOS floor.
    static let fetherOverline = Font.mono(.caption2, 11, .semibold)

    /// The wordmark is part of the logo lockup.
    static let fetherWordmark = Font.mono(.title3, 19, .semibold)

    /// Fixed-size glyphs on the gamepad keys: they scale with the on-screen pad, not with text size.
    static func fetherKey(_ size: CGFloat) -> Font {
        .custom("IBMPlexMono-SemiBold", fixedSize: size)
    }
}

/// The Fether mark: the app icon's feather in grayscale (LogoMarkGray), so no
/// orange appears inside the app.
struct FetherMark: View {
    var body: some View {
        Image("LogoMarkGray")
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

struct FetherWordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            FetherMark().frame(width: 26, height: 26)
            Text("fether")
                .font(.fetherWordmark)
                .foregroundStyle(Theme.porcelain)
        }
        .fetherChromeType()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fether")
    }
}

/// The top bar with the wordmark. Every upright screen uses it, so the wordmark never moves between them.
struct FetherHeader<Trailing: View>: View {
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            FetherWordmark()
            Spacer()
            trailing
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

extension FetherHeader where Trailing == EmptyView {
    init() { self.init { EmptyView() } }
}

/// A vertical scroll view with a hairline along its top edge, shown only once content has
/// scrolled under it. It separates the scrolling page from whatever is fixed above.
struct RuledScrollView<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -0.5 }
                    action: { scrolled = $0 }
        }
        .overlay(alignment: .top) {
            Theme.hairline.frame(height: 1).opacity(scrolled ? 1 : 0)
        }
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
            .font(.fetherOverline)
            .tracking(1.2)
            .fetherChromeType()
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
        .padding(.vertical, 8)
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
                Text(title).font(.fetherLabel).foregroundStyle(Theme.porcelainDim)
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
            .padding(.vertical, 8)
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
                .fetherChromeType()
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
                        .fetherChromeType()
                        .foregroundStyle(selected ? Theme.onAccent : Theme.porcelain)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background(selected ? Theme.accent : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.enamelHigh)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
    }
}
