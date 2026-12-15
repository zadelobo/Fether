import SwiftUI

/// First launch, step 1: team number; step 2: joining the robot's Wi-Fi. The tour of the panel tabs
/// and the turn-sideways step follow on the real panel (`PanelTour`, `TurnSidewaysView`).
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let landscape: Bool

    private enum Step { case team, wifi }
    @State private var step: Step = .team
    @FocusState private var teamFocused: Bool

    var body: some View {
        ZStack {
            Theme.enamel.ignoresSafeArea()
            switch step {
            case .team: teamStep.transition(.opacity)
            case .wifi: wifiStep.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: step)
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
                Button(action: toWiFi) {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle(height: 50))
                    .disabled(validTeam == nil)
                Button("Skip for Now", action: toWiFi)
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

    private func toWiFi() {
        teamFocused = false
        step = .wifi
    }

    // MARK: Step 2

    private var wifiStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                FetherWordmark()
                OnboardingHeading(step: 2, title: "Join the Robot's Wi-Fi",
                                  line: "Fether reaches the robot wirelessly, so the phone has to be on the robot's own network, not the school's or the venue's.")

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("How to Join")
                    Plate {
                        ForEach(Array(joinGuide.enumerated()), id: \.offset) { i, line in
                            if i > 0 { Rule() }
                            GuideRow(number: i + 1, text: line)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("This Phone")
                    Plate {
                        HStack(spacing: 10) {
                            NetworkLine(font: .fetherData)
                            Spacer(minLength: 8)
                            if onRobotNetwork {
                                Image(systemName: "checkmark")
                                    .font(.system(.footnote, weight: .bold))
                                    .foregroundStyle(Theme.green)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                    }
                    Text(statusNote)
                        .font(.fetherCaption)
                        .foregroundStyle(onRobotNetwork ? Theme.green : Theme.porcelainDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button(action: advance) {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle(height: 50))
                    .disabled(!canContinue)
                HStack {
                    Button("Back") { step = .team }
                    Spacer()
                    Button("Skip for Now", action: advance)
                }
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
    }

    private var onSystemcore: Bool {
        HostPreset.all.contains { $0.host == model.host.trimmingCharacters(in: .whitespaces) }
    }

    /// The steps, named for the robot this phone is set up for.
    private var joinGuide: [String] {
        let device = onSystemcore ? "Systemcore" : model.program == .ftc ? "Control Hub" : "radio"
        let network: String
        if onSystemcore {
            network = "Join the network named SYSTEMCORE."
        } else {
            let team = validTeam.map(String.init) ?? "1234"
            let example = model.program == .ftc ? "\(team)-RC" : "FRC-\(team)-NAME"
            network = validTeam == nil
                ? "Join the network with your team number in it, like \(example)."
                : "Join the network with \(team) in it, like \(example)."
        }
        return [
            "Turn on the robot. Its \(device) can take a minute to start broadcasting.",
            "Open iOS Settings and tap Wi-Fi.",
            network,
            "Enter the network's password if it asks for one.",
            "Come back to Fether. The line below shows the network once the phone is on it.",
        ]
    }

    private var onRobotNetwork: Bool {
        if case .network = model.wifi.reading { return model.wifiWarning == nil }
        return false
    }

    /// On the robot's network, or Fether can't tell because location is off.
    private var canContinue: Bool {
        if onRobotNetwork { return true }
        if case .hidden = model.wifi.reading { return true }
        return false
    }

    private var statusNote: String {
        if onRobotNetwork { return "On the robot's network." }
        switch model.wifi.reading {
        case .notAsked:
            return "Tap Show Wi-Fi Name so Fether can check. iOS asks for location access to share the name."
        case .hidden:
            return "Fether can't check the network without location access. Continue once you've joined it."
        case .noWiFi, .network:
            return "Not on the robot's network yet. Tap the line to see why."
        }
    }

    private func advance() {
        // The tour needs the upright panel; already sideways, go straight to the controller.
        if landscape { model.finishOnboarding() } else { model.tour = .drive }
    }

}

/// One numbered line of a how-to inside a Plate.
private struct GuideRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.fetherData)
                .foregroundStyle(Theme.porcelainDim)
                .frame(minWidth: 14, alignment: .leading)
            Text(text)
                .font(.fetherBody)
                .foregroundStyle(Theme.porcelain)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// "STEP n OF 4", a title and a line of explanation.
struct OnboardingHeading: View {
    let step: Int
    let title: String
    let line: String
    var titleFont: Font = .fetherDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STEP \(step) OF 4")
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

/// Step 3 runs on the real panel: one card per tab. Step 4 is turning sideways.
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
            OnboardingHeading(step: 3, title: tab.title, line: step.line, titleFont: .fetherTitle)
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

/// Step 4: turning the phone sideways finishes onboarding (ContentView watches the rotation).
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
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 24)
                OnboardingHeading(step: 4, title: "Turn Sideways",
                                  line: "The horizontal view gives you an on-screen controller. Turn the phone vertical at any time to come back to these tabs.")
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
