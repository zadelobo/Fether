import SwiftUI
import UIKit

/// Turns off iOS's rotation animation (snapshot spun 90° and stretched into the new shape),
/// so ContentView's crossfade between the panel and the controller is the only motion.
/// Place it anywhere in the hierarchy: its view controller is a child of the hosting
/// controller, so it hears about every rotation.
struct RotationAnimationSuppressor: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            UIView.setAnimationsEnabled(false)
            coordinator.animate(alongsideTransition: nil) { _ in
                UIView.setAnimationsEnabled(true)
            }
        }
    }
}
