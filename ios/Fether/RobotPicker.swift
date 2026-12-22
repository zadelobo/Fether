import AccessorySetupKit
import UIKit

/// Apple's picker of nearby devices, listing Wi-Fi networks whose names start like a robot's.
/// It's the only way iOS lets an app show nearby networks, and only by name prefix.
@available(iOS 18.0, *)
@MainActor
final class RobotPicker {
    static let shared = RobotPicker()

    enum Outcome {
        /// The full name of the network the driver picked.
        case picked(String)
        /// The driver closed the picker, with or without a robot in it.
        case closed
        /// The picker couldn't open, or didn't say which network was picked.
        case unavailable
    }

    /// One session for the app's life: AccessorySetupKit crashed when a session was invalidated after a search.
    /// Replaced only if iOS ends it.
    private var session: ASAccessorySession?
    private var active = false
    private var activating: [CheckedContinuation<Bool, Never>] = []
    private var outcome = Outcome.unavailable
    private var answer: CheckedContinuation<Outcome, Never>?

    func pick(prefixes: [String]) async -> Outcome {
        guard answer == nil else { return .closed }
        outcome = .unavailable
        guard await activate() else { return .unavailable }
        return await withCheckedContinuation { continuation in
            answer = continuation
            show(prefixes)
        }
    }

    /// The device picked earlier for this network, if iOS still has it.
    func accessory(for ssid: String) async -> ASAccessory? {
        guard await activate() else { return nil }
        return session?.accessories.first { $0.ssid == ssid }
    }

    private func activate() async -> Bool {
        if active { return true }
        return await withCheckedContinuation { continuation in
            activating.append(continuation)
            guard activating.count == 1 else { return }
            let session = ASAccessorySession()
            self.session = session
            session.activate(on: .main) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
            }
        }
    }

    private func activated(_ success: Bool) {
        active = success
        let waiting = activating
        activating = []
        waiting.forEach { $0.resume(returning: success) }
    }

    private func show(_ prefixes: [String]) {
        session?.showPicker(for: prefixes.map(Self.item)) { [weak self] error in
            // Without an error the picker's own dismissal ends the search.
            guard let error else { return }
            let cancelled = (error as? ASError)?.code == .userCancelled
            Task { @MainActor in
                if cancelled { self?.outcome = .closed }
                self?.finish()
            }
        }
    }

    private func handle(_ event: ASAccessoryEvent) {
        switch event.eventType {
        case .activated:
            activated(true)
        case .pickerDidPresent:
            outcome = .closed // unless something is picked
        case .accessoryAdded:
            // The descriptor only has the prefix; joining needs this, the whole name.
            outcome = event.accessory?.ssid.map(Outcome.picked) ?? .unavailable
        case .pickerDidDismiss:
            finish()
        case .invalidated:
            activated(false)
            finish()
        default:
            break
        }
    }

    private func finish() {
        answer?.resume(returning: outcome)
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
