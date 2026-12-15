import SwiftUI

/// First launch, step 1: team number. The tour of the panel tabs and the
/// turn-sideways step follow on the real panel (`PanelTour`, `TurnSidewaysView`).
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let landscape: Bool

    @FocusState private var teamFocused: Bool

    var body: some View {
        ZStack {
            Theme.enamel.ignoresSafeArea()
            teamStep
        }
    }

    // MARK: Step 1

    private var teamStep: some View {
        @Bindable var model = model
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                FetherWordmark()
                OnboardingHeading(step: 1, title: "Your Team",
                                  line: "Fether finds your robot on the field radio from your team number.")

                InkSegments(options: Program.allCases.map { ($0, $0.rawValue) },
                            selection: $model.program, height: 48)
                    .accessibilityLabel("Program")

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Team Number")
                    TextField("", text: $model.teamNumber,
                              prompt: Text("1234").foregroundStyle(Theme.outline))
                        .focused($teamFocused)
                        .keyboardType(.numberPad)
                        .textContentType(.none)
                        .font(.fetherDisplay)
                        .foregroundStyle(Theme.porcelain)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 64)
                        .background(Theme.enamelRaised, in: RoundedRectangle(cornerRadius: Theme.radius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius)
                            .stroke(teamFocused ? Theme.outline : Theme.hairline, lineWidth: 1))
                        .onChange(of: model.teamNumber) { _, t in
                            let digits = String(t.filter(\.isNumber).prefix(5))
                            if digits != t { model.teamNumber = digits }
                        }
                        .accessibilityLabel("Team Number")
                    addressLine
                }

                Text("Fether counts how many teams use it. Your program and team number are the only things it collects.")
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.porcelainDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        // Rides above the number pad, which has no return key.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button(action: advance) {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle(height: 50))
                    .disabled(validTeam == nil)
                Button("Skip for Now", action: advance)
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.porcelainDim)
                    .frame(minHeight: Theme.minTouch)
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .background(Theme.enamel)
        }
        .onAppear {
            // Landscape has no room for the number pad beside the field; let the driver tap in.
            if !landscape { teamFocused = true }
        }
    }

    private var validTeam: Int? { model.program.validTeam(model.teamNumber) }

    /// Shows what the number does, or why it can't be used.
    @ViewBuilder private var addressLine: some View {
        if model.teamNumber.isEmpty {
            Text(" ").font(.fetherCaption)
        } else if validTeam == nil {
            Text("\(model.program.rawValue) team numbers run 1 to \(model.program.maxTeam)")
                .font(.fetherCaption).foregroundStyle(Theme.scarlet)
        } else if let host = model.radioHost {
            Text(model.program == .ftc ? "Control Hub at \(host)" : "Robot at \(host)")
                .font(.fetherCaption).foregroundStyle(Theme.porcelainDim)
        }
    }

    private func advance() {
        teamFocused = false
        // The tour needs the upright panel; already sideways, go straight to the controller.
        if landscape { model.finishOnboarding() } else { model.tour = .drive }
    }

}

/// A phone outline that turns a quarter to the right, holds, and comes back.
struct TurningPhone: View {
    let animate: Bool

    var body: some View {
        Group {
            if animate {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.2) / 3.2
                    phone(angle: angle(at: t))
                        .opacity(t > 0.88 ? max(0, 1 - (t - 0.88) * 12) : min(1, t * 12))
                }
            } else {
                phone(angle: 90)
            }
        }
        .accessibilityHidden(true)
    }

    /// Over a 3.2 s loop (t in 0..<1): hold upright, turn, hold sideways; the loop restarts while faded.
    private func angle(at t: Double) -> Double {
        switch t {
        case ..<0.2: return 0
        case ..<0.45:
            let p = (t - 0.2) / 0.25
            return 90 * (p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2)
        default: return 90
        }
    }

    private func phone(angle: Double) -> some View {
        let sideways = angle >= 90
        return ZStack {
            RoundedRectangle(cornerRadius: 16)
                .stroke(sideways ? Theme.porcelain : Theme.outline, lineWidth: 2)
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.outline)
                .frame(width: 26, height: 4)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 10)
            if sideways {
                // A hint of the sticks once it lands.
                HStack(spacing: 34) {
                    Circle().stroke(Theme.porcelainDim, lineWidth: 1.5).frame(width: 26)
                    Circle().stroke(Theme.porcelainDim, lineWidth: 1.5).frame(width: 26)
                }
                .rotationEffect(.degrees(-90))
                .transition(.opacity)
            }
        }
        .frame(width: 92, height: 180)
        .rotationEffect(.degrees(angle))
        .animation(.easeOut(duration: 0.2), value: sideways)
    }
}

/// "STEP n OF 3", a title and a line of explanation.
struct OnboardingHeading: View {
    let step: Int
    let title: String
    let line: String
    var titleFont: Font = .fetherDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STEP \(step) OF 3")
                .font(.fetherOverline)
                .tracking(1.2)
                .foregroundStyle(Theme.porcelainDim)
            Text(title)
                .font(titleFont)
                .foregroundStyle(Theme.porcelain)
                .accessibilityAddTraits(.isHeader)
            Text(line)
                .font(.fetherBody)
                .foregroundStyle(Theme.porcelainDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Step 2 runs on the real panel: one card per tab. Step 3 is turning sideways.
enum TourStep: Int, CaseIterable {
    case drive, log, settings, turn

    var tab: PanelTab? {
        switch self {
        case .drive: return .drive
        case .log: return .log
        case .settings: return .settings
        case .turn: return nil
        }
    }

    var next: TourStep? { TourStep(rawValue: rawValue + 1) }
    var previous: TourStep? { TourStep(rawValue: rawValue - 1) }

    var line: String {
        switch self {
        case .drive:
            return "From here, you can enable and disable the robot, see robot connection information, and pick a drive mode. While in vertical orientation, you can drive the robot via a wired or Bluetooth controller."
        case .log:
            return "This tab lets you view messages from the robot and Fether in the same view. You can change the log level to be more verbose or concise here as well."
        case .settings:
            return "Look here to change team number, robot address, and other settings to modify your experience."
        case .turn:
            return ""
        }
    }
}

/// Dims a panel tab's content and points a card at that tab in the bar below.
struct PanelTour: View {
    @Environment(AppModel.self) private var model
    let step: TourStep
    let tab: PanelTab

    var body: some View {
        GeometryReader { geo in
            let index = CGFloat(PanelTab.allCases.firstIndex(of: tab) ?? 0)
            // Matches the tab bar: 12 pt of padding, then three equal items.
            let caretX = 12 + (geo.size.width - 24) * (index + 0.5) / CGFloat(PanelTab.allCases.count)
            ZStack(alignment: .bottom) {
                Theme.enamel.opacity(0.92)
                    .contentShape(Rectangle())
                VStack(spacing: 0) {
                    card
                    Caret()
                        .fill(Theme.enamelHigh)
                        .overlay(Caret().stroke(Theme.outline, lineWidth: 1).mask(alignment: .bottom) {
                            Rectangle().frame(height: 11)
                        })
                        .frame(width: 22, height: 11)
                        .offset(y: -1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: caretX - 11 - 16)
                }
                .padding(.horizontal, 16)
                .animation(.snappy(duration: 0.3), value: caretX)
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingHeading(step: 2, title: tab.title, line: step.line, titleFont: .fetherTitle)
            HStack {
                if let previous = step.previous {
                    Button("Back") { model.tour = previous }
                        .font(.fetherLabel)
                        .foregroundStyle(Theme.porcelainDim)
                        .frame(minHeight: Theme.minTouch)
                }
                Spacer()
                Button(action: { model.tour = step.next }) {
                    Text("Next").frame(minWidth: 72)
                }
                .buttonStyle(InkButtonStyle())
            }
        }
        .padding(20)
        .background(Theme.enamelHigh, in: RoundedRectangle(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.outline, lineWidth: 1))
        .frame(maxWidth: 520)
    }
}

private struct Caret: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

/// Step 3: turning the phone sideways finishes onboarding (ContentView watches the rotation).
struct TurnSidewaysView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.enamel.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                FetherWordmark()
                Spacer(minLength: 24)
                TurningPhone(animate: !reduceMotion)
                    .frame(height: 200)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 24)
                OnboardingHeading(step: 3, title: "Turn Sideways",
                                  line: "Sideways is the controller. Turn upright any time to come back to these tabs.")
                Spacer(minLength: 24)
                Button("Back") { model.tour = .settings }
                    .font(.fetherLabel)
                    .foregroundStyle(Theme.porcelainDim)
                    .frame(minHeight: Theme.minTouch)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}
