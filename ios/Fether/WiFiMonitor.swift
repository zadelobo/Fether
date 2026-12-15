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

    /// Whether an SSID looks like the network the robot is on, or nil when there's nothing to check against.
    /// Systemcore's own access point is named SYSTEMCORE; an FRC radio is FRC-1234-NAME;
    /// an FTC Control Hub is 12345-RC (12345-A-RC for a spare).
    static func matches(ssid: String, host: String, program: Program, team: String) -> Bool? {
        if HostPreset.all.contains(where: { $0.host == host.trimmingCharacters(in: .whitespaces) }) {
            return ssid.localizedCaseInsensitiveContains("systemcore")
        }
        guard let n = program.validTeam(team) else { return nil }
        let segments = ssid.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return segments.contains { Int($0) == n }
    }
}
