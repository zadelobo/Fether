import AccessorySetupKit
import UIKit

/// Apple's picker of nearby devices, listing Wi-Fi networks whose names start like a robot's.
/// It's the only way iOS lets an app show nearby networks, and only by name prefix.
@available(iOS 18.0, *)
@MainActor
final class RobotPicker {
    static let shared = RobotPicker()

    /// One session for the app's life: AccessorySetupKit crashed when a session was invalidated after a search.
    /// Replaced only if iOS ends it.
    private var session: ASAccessorySession?
    private var active = false
    private var prefixes: [String] = []
    private var picked: String?
    private var answer: CheckedContinuation<String?, Never>?

    /// The full name of the network the driver picked, or nil if they closed the picker,
    /// nothing was found, or it couldn't open.
    func pick(prefixes: [String]) async -> String? {
        guard answer == nil else { return nil }
        self.prefixes = prefixes
        picked = nil
        return await withCheckedContinuation { continuation in
            answer = continuation
            if active { return show() }
            let session = ASAccessorySession()
            self.session = session
            session.activate(on: .main) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
            }
        }
    }

    private func show() {
        session?.showPicker(for: prefixes.map(Self.item)) { [weak self] error in
            // Without an error the picker's own dismissal ends the search.
            guard error != nil else { return }
            Task { @MainActor in self?.finish() }
        }
    }

    private func handle(_ event: ASAccessoryEvent) {
        switch event.eventType {
        case .activated:
            active = true
            show()
        case .accessoryAdded:
            // The descriptor only has the prefix; joining needs this, the whole name.
            picked = event.accessory?.ssid
        case .pickerDidDismiss:
            finish()
        case .invalidated:
            active = false
            finish()
        default:
            break
        }
    }

    private func finish() {
        answer?.resume(returning: picked)
        answer = nil
    }

    private static func item(_ prefix: String) -> ASPickerDisplayItem {
        let descriptor = ASDiscoveryDescriptor()
        descriptor.ssidPrefix = prefix
        let name = switch prefix {
        case "SYSTEMCORE": "Systemcore"
        case "FRC-": "FRC Robot Radio"
        default: "Team \(prefix.filter(\.isNumber))"
        }
        return ASPickerDisplayItem(name: name, productImage: UIImage(named: "LogoMarkGray") ?? UIImage(),
                                   descriptor: descriptor)
    }
}
