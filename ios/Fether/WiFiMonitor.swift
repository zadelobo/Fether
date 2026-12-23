import CoreLocation
import FetherCore
import NetworkExtension
import UIKit

/// The Wi-Fi network the phone is on, so a driver notices before blaming the robot.
/// iOS hands an app the network name only with the Access Wi-Fi Information entitlement
/// and location permission, so nothing is read until the driver asks for it.
@MainActor
@Observable
final class WiFiMonitor: NSObject, CLLocationManagerDelegate {
    enum Reading: Equatable {
        /// Location hasn't been asked for yet; tapping asks.
        case notAsked
        /// Location was refused or restricted; tapping opens Settings.
        case hidden
        /// Allowed, but the phone isn't on Wi-Fi.
        case noWiFi
        case network(String)
    }

    private(set) var reading: Reading = .notAsked

    /// Networks this phone has driven the robot on or found it on, most recent first.
    private(set) var drivenNetworks: [String] = UserDefaults.standard.stringArray(forKey: drivenKey) ?? []
    /// The network a join is being tried on, while one is.
    private(set) var joining: String?
    /// The driver is looking for a robot's network, before there's one to join.
    private(set) var finding = false
    var busy: Bool { finding || joining != nil }
    /// The network iOS is being asked to join right now, not while the driver is still entering its password.
    var joiningNow: String? { passwordRequest == nil ? joining : nil }
    /// Why the last join ended with the phone on none of the networks tried; cleared once shown.
    var joinFailure: Warning?
    /// Puts a line in the Log tab. Never given a password.
    @ObservationIgnored var log: (LogLevel, String) -> Void = { _, _ in }
    /// What the driver is being asked for, while the sheet is up.
    var passwordRequest: PasswordRequest?

    struct PasswordRequest: Identifiable {
        var id: String { ssid }
        /// The network, or the suggested start of its name when `byName`.
        let ssid: String
        /// Ask for the start of the network's name too.
        var byName = false
    }

    struct NetworkEntry {
        var name: String
        /// Empty for an open network.
        var password: String
    }

    private static let drivenKey = "drivenNetworks"
    private static let drivenLimit = 5

    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var passwordAnswer: CheckedContinuation<NetworkEntry?, Never>?

    override init() {
        super.init()
        WiFiPasswords.clearFromEarlierInstall()
        location.delegate = self
        reading = Self.reading(for: location.authorizationStatus)
    }

    /// The driver tapped the network line.
    func tap() {
        switch location.authorizationStatus {
        case .notDetermined:
            location.requestWhenInUseAuthorization()
        case .denied, .restricted:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        default:
            refresh()
        }
    }

    /// Re-reads the network every few seconds while any view showing it is on screen.
    /// Counted, because the controller and Drive tab crossfade and briefly overlap.
    func start() {
        watchers += 1
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        watchers = max(watchers - 1, 0)
        guard watchers == 0 else { return }
        polling?.cancel()
        polling = nil
    }

    @ObservationIgnored private var watchers = 0

    func refresh() {
        let status = location.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            reading = Self.reading(for: status)
            return
        }
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            let ssid = network?.ssid
            Task { @MainActor [weak self] in
                self?.reading = ssid.map { .network($0) } ?? .noWiFi
            }
        }
    }

    /// The robot confirmed it's enabled: remember the network the phone is on.
    func rememberDriven() {
        guard case let .network(ssid) = reading else { return }
        remember(ssid)
    }

    private func remember(_ ssid: String) {
        var list = drivenNetworks.filter { $0 != ssid }
        list.insert(ssid, at: 0)
        list.dropFirst(Self.drivenLimit).forEach(WiFiPasswords.remove)
        drivenNetworks = Array(list.prefix(Self.drivenLimit))
        UserDefaults.standard.set(drivenNetworks, forKey: Self.drivenKey)
    }

    /// Asks iOS to join each network in turn, stopping at the first the phone ends up on.
    /// The driver enters a network's password the first time, or again when `askAgain` is set.
    /// iOS confirms each join with the driver; declining, or closing the password sheet, stops the run.
    /// `search` is offered if none of them can be joined.
    func join(_ candidates: [String], askAgain: Bool = false, search: Search) {
        guard !busy, !candidates.isEmpty else { return }
        joining = candidates[0]
        Task { await joinInOrder(candidates, askAgain: askAgain, search: search) }
    }

    /// The password sheet closed: what was entered, or nil if the driver cancelled.
    func answerPassword(_ entry: NetworkEntry?) {
        passwordAnswer?.resume(returning: entry)
        passwordAnswer = nil
    }

    private func ask(_ request: PasswordRequest) async -> NetworkEntry? {
        await withCheckedContinuation { answer in
            passwordAnswer = answer
            passwordRequest = request
        }
    }

    /// Looks for a robot this phone doesn't know yet. iOS 18 and later list nearby ones in Apple's picker;
    /// closing it ends the search. Before that, or when it can't open, the driver enters how the name starts.
    func find(_ search: Search) {
        guard !busy else { return }
        finding = true
        Task {
            if #available(iOS 18.0, *) {
                switch await RobotPicker.shared.pick(prefixes: search.prefixes) {
                case let .picked(ssid):
                    // Remembered now, because iOS may leave a robot out of the picker once it's been picked.
                    remember(ssid)
                    finding = false
                    join([ssid], search: search)
                    return
                case .closed:
                    finding = false
                    return
                case .unavailable:
                    break
                }
            }
            await joinByName(search)
            finding = false
            refresh()
        }
    }

    private func joinByName(_ search: Search) async {
        guard let entry = await ask(PasswordRequest(ssid: search.suggested, byName: true)) else { return }
        let start = entry.name.trimmingCharacters(in: .whitespaces)
        let config = entry.password.isEmpty
            ? NEHotspotConfiguration(ssidPrefix: start)
            : NEHotspotConfiguration(ssidPrefix: start, passphrase: entry.password, isWEP: false)
        config.joinOnce = false
        let manager = NEHotspotConfigurationManager.shared
        var reason: String?
        do {
            try await manager.apply(config)
        } catch {
            let code = (error as NSError).code
            if code == NEHotspotConfigurationError.userDenied.rawValue { return }
            if code != NEHotspotConfigurationError.alreadyAssociated.rawValue { reason = error.localizedDescription }
        }
        if reason == nil, let ssid = await associated(where: { $0.hasPrefix(start) }) {
            WiFiPasswords.save(entry.password, for: ssid)
            remember(ssid)
            return
        }
        manager.removeConfiguration(forSSID: start)
        var message = "Couldn't join a network starting with \u{201C}\(start)\u{201D}. Check that Wi-Fi is on, "
            + "the robot is powered and in range, and the name and password are right. Capital letters matter."
        if let reason { message += " iOS said: \(reason)" }
        joinFailure = Warning(title: "Couldn't Join", message: message, fix: .find(search))
    }

    private func joinInOrder(_ candidates: [String], askAgain: Bool, search: Search) async {
        defer {
            joining = nil
            refresh()
        }
        let manager = NEHotspotConfigurationManager.shared
        var reason: String?
        var denied = false
        for ssid in candidates {
            joining = ssid
            let saved = askAgain ? nil : WiFiPasswords.password(for: ssid)
            var entered: String?
            if saved == nil {
                entered = await ask(PasswordRequest(ssid: ssid))?.password
                if entered == nil { return }
            }
            let password = saved ?? entered ?? ""
            do {
                try await configure(ssid, password: password)
            } catch {
                let code = (error as NSError).code
                if code == NEHotspotConfigurationError.userDenied.rawValue { return }
                if code != NEHotspotConfigurationError.alreadyAssociated.rawValue {
                    reason = error.localizedDescription
                    denied = code == NEHotspotConfigurationError.systemDenied.rawValue
                    manager.removeConfiguration(forSSID: ssid)
                    continue
                }
            }
            if await associated(where: { $0 == ssid }) != nil {
                // Kept only once it has worked, so a mistyped one is never remembered.
                if let entered { WiFiPasswords.save(entered, for: ssid) }
                return
            }
            manager.removeConfiguration(forSSID: ssid)
        }
        let names = candidates.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")
        var message = "Couldn't join \(names). Check that Wi-Fi is on, the robot is powered and in range, "
            + "and the password is right."
        if let reason { message += " iOS said: \(reason)" }
        if denied { message += " Join it in iOS Settings > Wi-Fi instead." }
        joinFailure = Warning(title: "Couldn't Join", message: message, fix: .enterPassword(candidates[0]),
                              otherFix: .find(search))
    }

    /// Asks iOS for one network, the usual way first because that join lasts. iOS can deny it for a robot
    /// picked in Apple's picker; those have their own call, whose join ends once Fether is in the background.
    private func configure(_ ssid: String, password: String) async throws {
        let manager = NEHotspotConfigurationManager.shared
        let config = password.isEmpty
            ? NEHotspotConfiguration(ssid: ssid)
            : NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        config.joinOnce = false // a join-once network drops when Fether goes to the background
        do {
            try await manager.apply(config)
        } catch {
            log(.warn, Self.describe(error, joining: ssid, by: "configuration"))
            guard #available(iOS 18.0, *),
                  (error as NSError).code == NEHotspotConfigurationError.systemDenied.rawValue,
                  let robot = await RobotPicker.shared.accessory(for: ssid) else { throw error }
            do {
                if password.isEmpty {
                    try await manager.joinAccessoryHotspotWithoutSecurity(robot)
                } else {
                    try await manager.joinAccessoryHotspot(robot, passphrase: password)
                }
                log(.info, "Wi-Fi: iOS accepted \(ssid) as a picked accessory")
            } catch {
                log(.warn, Self.describe(error, joining: ssid, by: "accessory"))
                throw error
            }
        }
    }

    private static func describe(_ error: Error, joining ssid: String, by way: String) -> String {
        "Wi-Fi: joining \(ssid) by \(way) failed: \(error.localizedDescription) (code \((error as NSError).code))"
    }

    /// iOS can report a join as done without the phone joining, so read the network back to be sure.
    private func associated(where matches: (String) -> Bool) async -> String? {
        for _ in 0..<6 {
            if let ssid = await NEHotspotNetwork.fetchCurrent()?.ssid, matches(ssid) { return ssid }
            try? await Task.sleep(for: .seconds(1))
        }
        return nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }

    private static func reading(for status: CLAuthorizationStatus) -> Reading {
        switch status {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .hidden
        default: return .noWiFi
        }
    }

    /// Why the network line is amber, shown when the driver taps it.
    struct Warning: Equatable, Identifiable {
        var id: String { title }
        let title: String
        let message: String
        /// A one-tap change to Fether's own settings that would match the network, when there is one.
        var fix: Fix?
        /// Offered under `fix`, when there's another way out.
        var otherFix: Fix?
    }

    /// What a robot's network might be called. A robot radio is preferred over the Systemcore's own Wi-Fi.
    struct Search: Equatable {
        /// How the name most likely starts: the team's radio, once there's a team number.
        let suggested: String
        /// Every start worth listing, radios first.
        let prefixes: [String]

        init(program: Program, team: String) {
            let number = program.validTeam(team)
            if let number {
                suggested = program == .ftc ? "\(number)-" : "FRC-\(number)"
            } else {
                suggested = "SYSTEMCORE"
            }
            prefixes = (number.map { ["\($0)"] } ?? []) + ["FRC-", "SYSTEMCORE"]
        }
    }

    enum Fix: Equatable {
        case useSystemcore
        case useRadio(Program)
        /// Networks the robot has been driven on before that fit the current settings, most recent first.
        case join([String])
        /// Asks for this network's password again, in case the last one was wrong, then joins it.
        case enterPassword(String)
        /// Looks for a robot's network that this phone doesn't know yet.
        case find(Search)
        /// Asks for the location access that shows the network name, or opens Settings once refused.
        case showName(denied: Bool)

        var label: String {
            switch self {
            case .useSystemcore: return "Use Systemcore AP"
            case let .showName(denied): return denied ? "Open Settings" : "Continue"
            case .enterPassword: return "Enter Password Again"
            case .find: return "Find Robot Wi-Fi"
            case let .useRadio(p): return "Use \(p.rawValue) \(p.radioName)"
            case let .join(networks):
                return networks.count == 1 ? "Join \u{201C}\(networks[0])\u{201D}" : "Join Previous Network"
            }
        }
    }

    /// Why the network name isn't showing, or nil when it can.
    static func nameExplanation(for reading: Reading) -> Warning? {
        let denied: Bool
        switch reading {
        case .notAsked: denied = false
        case .hidden: denied = true
        case .noWiFi, .network: return nil
        }
        return Warning(title: "Show Wi-Fi Name",
                       message: "iOS can only show the Wi-Fi SSID when it has Location Access, "
                           + "which lets Fether help you diagnose connection issues with your robot.",
                       fix: .showName(denied: denied))
    }

    /// Why the phone's Wi-Fi doesn't look like the robot's, or nil when it does or there's nothing to check.
    /// When no settings change would fix it, offers to rejoin a network the robot was driven on before,
    /// trying only those that fit the current settings so a changed team never lands on an old radio,
    /// and to look for one it hasn't been on.
    static func warning(for reading: Reading, host: String, program: Program, team: String,
                        driven: [String]) -> Warning? {
        guard var warning = diagnose(reading, host: host, program: program, team: team) else { return nil }
        if warning.fix == nil {
            var current: String?
            if case let .network(ssid) = reading { current = ssid }
            let candidates = driven.filter {
                $0 != current && diagnose(.network($0), host: host, program: program, team: team) == nil
            }
            let find = Fix.find(Search(program: program, team: team))
            warning.fix = candidates.isEmpty ? find : .join(candidates)
            warning.otherFix = candidates.isEmpty ? nil : find
        }
        return warning
    }

    /// Systemcore's own access point is named SYSTEMCORE; an FRC radio is FRC-1234-NAME;
    /// an FTC Control Hub is 12345-RC (12345-A-RC for a spare).
    private static func diagnose(_ reading: Reading, host: String, program: Program, team: String) -> Warning? {
        let ssid: String
        switch reading {
        case .notAsked, .hidden:
            return nil
        case .noWiFi:
            return Warning(title: "Not on Wi-Fi",
                           message: "Wi-Fi is off, or the phone hasn't joined a network. "
                               + "Turn on Wi-Fi and join the robot's network in iOS Settings > Wi-Fi.")
        case let .network(name):
            ssid = name
        }

        let segments = ssid.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let onSystemcore = ssid.localizedCaseInsensitiveContains("systemcore")
        // The program the network's name points to, if it looks like a team radio or Control Hub.
        var namedProgram: Program?
        if segments.first?.caseInsensitiveCompare("FRC") == .orderedSame {
            namedProgram = .frc
        } else if segments.count >= 2, Int(segments[0]) != nil,
                  segments.last?.caseInsensitiveCompare("RC") == .orderedSame {
            namedProgram = .ftc
        }
        let quoted = "\u{201C}\(ssid)\u{201D}"
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)

        if let preset = HostPreset.all.first(where: { $0.host == trimmedHost }) {
            if onSystemcore { return nil }
            let n = program.validTeam(team)
            let hasTeam = n.map { n in segments.contains { Int($0) == n } } ?? false
            guard namedProgram != nil || hasTeam else {
                return Warning(title: "Wrong Network",
                               message: "Fether is set to \(preset.name), but the phone is on \(quoted). "
                                   + "Join the network named SYSTEMCORE in iOS Settings > Wi-Fi.")
            }
            let kind = namedProgram ?? program
            var steps: [String] = []
            if kind != program { steps.append("switch Team Info to \(kind.rawValue)") }
            if kind.radioHost(team: team) == nil { steps.append("enter your team number") }
            steps.append("pick \(kind.radioName) under Connection")
            return Warning(title: "Wrong Connection",
                           message: "\(quoted) looks like \(kind.deviceDescription), but Fether is set to \(preset.name). "
                               + "In Fether's Settings, \(steps.joined(separator: ", then ")).",
                           fix: kind.radioHost(team: team) == nil ? nil : .useRadio(kind))
        }

        if onSystemcore {
            return Warning(title: "Wrong Connection",
                           message: "The phone is on Systemcore's own network, but Fether is set to \(trimmedHost). "
                               + "In Fether's Settings, pick Systemcore AP under Connection.",
                           fix: .useSystemcore)
        }
        if let named = namedProgram, named != program {
            return Warning(title: "Wrong Program",
                           message: "\(quoted) looks like \(named.deviceDescription), but Team Info is set to \(program.rawValue). "
                               + "In Fether's Settings, switch Team Info to \(named.rawValue).",
                           fix: named.radioHost(team: team) == nil ? nil : .useRadio(named))
        }
        guard let n = program.validTeam(team) else { return nil }
        if segments.contains(where: { Int($0) == n }) { return nil }
        return Warning(title: "Wrong Network",
                       message: "\(quoted) doesn't include team \(n). \(program.rawValue) \(program.radioName)s are named like "
                           + "\(program.exampleSSID(team: n)). Join your robot's network in iOS Settings > Wi-Fi, "
                           + "or check the team number in Fether's Settings.")
    }
}

private extension Program {
    /// Matches the row name in Settings > Connection.
    var radioName: String { self == .ftc ? "Control Hub" : "Robot Radio" }
    var deviceDescription: String { self == .ftc ? "an FTC Control Hub" : "an FRC robot radio" }
    func exampleSSID(team n: Int) -> String { self == .ftc ? "\(n)-RC" : "FRC-\(n)-NAME" }
}

