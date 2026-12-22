import SwiftUI

/// Landscape is the controller; portrait is the panel. Rotating never changes
/// enable state; in portrait touch sends neutral and a physical controller still drives.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lostPad: String?
    @State private var lastPadName: String?
    /// The Wi-Fi fix picked in the warning sheet. It runs once the sheet is gone, since it can open another.
    @State private var pickedFix: WiFiMonitor.Fix?
    @State private var wifiEntry = WiFiMonitor.NetworkEntry(name: "", password: "")
    /// The driver pressed Join, rather than closing the password sheet.
    @State private var passwordEntered = false

    private static let controllerMaxType = DynamicTypeSize.xxxLarge
    private static let panelMaxType = DynamicTypeSize.accessibility3

    /// Closes the name pop-up without the cover's slide, so it leaves in place.
    private func closeNamePopup() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.wifiNameExplaining = nil }
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var wifi = model.wifi
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height || DebugPreview.forceLandscape
            ZStack {
                if !model.onboarded && model.tour == nil {
                    OnboardingView(landscape: landscape)
                        .dynamicTypeSize(...Self.panelMaxType)
                        .transition(.opacity)
                } else if landscape {
                    // Fixed layout around the sticks: text grows with the user's size, up to a ceiling.
                    ControllerScreen()
                        .dynamicTypeSize(...Self.controllerMaxType)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                } else {
                    PanelScreen()
                        .dynamicTypeSize(...Self.panelMaxType)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                }
                if let lostPad {
                    Text("Controller lost: \(lostPad). Touch controls are back.")
                        .font(.fetherLabel)
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Theme.amber, in: RoundedRectangle(cornerRadius: Theme.radius))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 12)
                        .transition(.opacity)
                }
            }
            // iOS's rotation animation is off (RotationAnimationSuppressor); the screens crossfade instead.
            // Each screen pins its size, so the one fading out keeps its old shape instead of reflowing.
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: landscape)
            .background { RotationAnimationSuppressor().frame(width: 0, height: 0) }
            // Screenshot aid for simulators that can't rotate: turn the interface itself, so the
            // controller gets real landscape safe areas and corners.
            .task {
                guard DebugPreview.forceLandscape else { return }
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            // Touch drives only from the controller, never from behind onboarding.
            .onChange(of: landscape && model.onboarded, initial: true) { _, l in model.touchVisible = l }
            // Turning sideways at any point in the tour ends it on the controller.
            .onChange(of: landscape) { _, l in
                if l, model.tour != nil {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { model.finishOnboarding() }
                }
            }
        }
        .sheet(isPresented: $model.showTroubleshooting) { TroubleshootingSheet() }
        .sheet(item: $model.wifiExplaining) {
            if let pickedFix { model.applyWiFiFix(pickedFix) }
            pickedFix = nil
        } content: { shown in
            InfoSheet(title: shown.title, message: shown.message, action: shown.fix?.label,
                      otherAction: shown.otherFix?.label, perform: { pickedFix = shown.fix },
                      performOther: { pickedFix = shown.otherFix })
        }
        .sheet(item: $wifi.passwordRequest) {
            wifi.answerPassword(passwordEntered ? wifiEntry : nil)
            passwordEntered = false
            wifiEntry = .init(name: "", password: "")
        } content: { request in
            InfoSheet(title: request.byName ? "Find Robot Wi-Fi" : "Wi-Fi Password",
                      message: (request.byName
                          ? "Enter how the network's name starts, and its password. iOS joins a nearby match. "
                          : "Enter the password for \u{201C}\(request.ssid)\u{201D}. ")
                          + "Fether saves the password on this phone and won't ask again. "
                          + "If the network has no password, leave it blank.",
                      action: "Join",
                      dismissLabel: "Cancel",
                      networkName: request.byName ? $wifiEntry.name : nil,
                      password: $wifiEntry.password,
                      perform: { passwordEntered = true })
                .onAppear { wifiEntry.name = request.ssid }
        }
        // Not an alert: iOS aligns an alert's title to the leading edge.
        .fullScreenCover(item: $model.wifiNameExplaining) { shown in
            NamePopup(title: shown.title, message: shown.message, action: shown.fix?.label ?? "Continue") {
                closeNamePopup()
                if let fix = shown.fix { model.applyWiFiFix(fix) }
            } dismiss: {
                closeNamePopup()
            }
        }
        .sheet(isPresented: $model.confirmRestartOnboarding) {
            InfoSheet(title: "Restart onboarding?",
                      message: "The first-launch tour runs again. Your settings are kept.",
                      action: "Restart",
                      dismissLabel: "Cancel",
                      perform: { model.restartOnboarding() })
        }
        .onChange(of: model.gamepads.active?.id) { old, new in
            guard new == nil, old != nil else { return }
            lostPad = lastPadName ?? "Controller"
            Task {
                try? await Task.sleep(for: .seconds(4))
                withAnimation(reduceMotion ? nil : .default) { lostPad = nil }
            }
        }
        .onChange(of: model.gamepads.active?.name) { _, name in if let name { lastPadName = name } }
        .tint(Theme.accent)
    }
}

/// DEBUG-only launch arguments for screenshots: `-onboarding` (replay first launch), `-coach` (gesture tutorial), `-previewTour <drive|log|settings|turn>`, `-forceLandscape`, `-previewTab <drive|log|settings>`, `-previewGlow <offline|connecting|disabled|pending|enabled>`, `-noGamepad` (ignore connected controllers; the Simulator always reports one).
enum DebugPreview {
    #if DEBUG
    static let onboarding = ProcessInfo.processInfo.arguments.contains("-onboarding")
    static let coach = ProcessInfo.processInfo.arguments.contains("-coach")
    static let tour: TourStep? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-previewTour"), i + 1 < args.count else { return nil }
        return TourStep.allCases.first { "\($0)" == args[i + 1] }
    }()
    static let forceLandscape = ProcessInfo.processInfo.arguments.contains("-forceLandscape")
    static let noGamepad = ProcessInfo.processInfo.arguments.contains("-noGamepad")
    static let tab: PanelTab? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-previewTab"), i + 1 < args.count else { return nil }
        return PanelTab(rawValue: args[i + 1])
    }()
    static let glow: Glow? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-previewGlow"), i + 1 < args.count else { return nil }
        switch args[i + 1] {
        case "offline": return .offline
        case "connecting": return .connecting
        case "disabled": return .disabled
        case "pending": return .pending
        case "enabled": return .enabled
        default: return nil
        }
    }()
    #else
    static let onboarding = false
    static let coach = false
    static let tour: TourStep? = nil
    static let forceLandscape = false
    static let noGamepad = false
    static let tab: PanelTab? = nil
    static let glow: Glow? = nil
    #endif
}
