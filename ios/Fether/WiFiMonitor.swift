import CoreLocation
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

    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private var polling: Task<Void, Never>?

    override init() {
        super.init()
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
    struct Warning: Equatable {
        let title: String
        let message: String
        /// A one-tap change to Fether's own settings that would match the network, when there is one.
        var fix: Fix?
    }

    enum Fix: Equatable {
        case useSystemcore
        case useRadio(Program)

        var label: String {
            switch self {
            case .useSystemcore: return "Use Systemcore AP"
            case let .useRadio(p): return "Use \(p.rawValue) \(p.radioName)"
            }
        }
    }

    /// Why the phone's Wi-Fi doesn't look like the robot's, or nil when it does or there's nothing to check.
    /// Systemcore's own access point is named SYSTEMCORE; an FRC radio is FRC-1234-NAME;
    /// an FTC Control Hub is 12345-RC (12345-A-RC for a spare).
    static func warning(for reading: Reading, host: String, program: Program, team: String) -> Warning? {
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

