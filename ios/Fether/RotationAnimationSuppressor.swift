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
            // Switching animations off is app-wide, so it must always come back on: left off,
            // sheets (the troubleshooting one) silently fail to present until the next rotation.
            UIView.setAnimationsEnabled(false)
            let queued = coordinator.animate(alongsideTransition: nil) { _ in
                UIView.setAnimationsEnabled(true)
            }
            // A size change with no transition to ride (at launch, or returning from the
            // background) never runs the completion above.
            if !queued { UIView.setAnimationsEnabled(true) }
        }

        // Belt and braces: once the screen is up, animations are on.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            UIView.setAnimationsEnabled(true)
        }
    }
}
