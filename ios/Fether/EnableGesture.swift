import SwiftUI
import UIKit

/// Watches every touch in the window for three fingers landing together.
///
/// It never claims or cancels touches, so the sticks and buttons underneath keep
/// working; the model ignores touch input while a group is down instead.
/// Fingers already resting on a control (a thumb on a stick) don't count: the
/// three must land within `window` seconds of each other.
final class ThreeFingerRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onDown: () -> Void = {}
    /// Upward travel of the group as a fraction of the commit distance.
    var onMove: (Double) -> Void = { _ in }
    var onEnd: () -> Void = {}

    /// Fraction of the window height the group must travel upward to commit.
    var commitFraction: CGFloat = 0.45
    private let window: TimeInterval = 0.35

    private var starts: [ObjectIdentifier: (point: CGPoint, time: TimeInterval)] = [:]
    private var group: Set<ObjectIdentifier>?
    private var live: [ObjectIdentifier: UITouch] = [:]

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches {
            let id = ObjectIdentifier(t)
            starts[id] = (t.location(in: view), t.timestamp)
            live[id] = t
        }
        guard group == nil, let now = touches.first?.timestamp else { return }
        let recent = starts.filter { now - $0.value.time <= window }
        if recent.count >= 3 {
            group = Set(recent.sorted { $0.value.time > $1.value.time }.prefix(3).map(\.key))
            onDown()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let group, let height = view?.bounds.height, height > 0 else { return }
        var rise: CGFloat = 0
        for id in group {
            guard let t = live[id], let s = starts[id] else { continue }
            rise += s.point.y - t.location(in: view).y
        }
        onMove(Double(rise / CGFloat(group.count) / (height * commitFraction)))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        for t in touches {
            let id = ObjectIdentifier(t)
            starts[id] = nil
            live[id] = nil
            if group?.remove(id) != nil, group?.isEmpty == true {
                group = nil
                onEnd()
            }
        }
        if live.isEmpty { state = .failed }
    }

    override func reset() {
        if group != nil { onEnd() }
        starts = [:]
        live = [:]
        group = nil
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Installs a `ThreeFingerRecognizer` on the window while this view is on screen,
/// and turns off iOS's own three-finger undo/redo gestures for the app.
struct ThreeFingerGesture: UIViewRepresentable {
    let onDown: () -> Void
    let onMove: (Double) -> Void
    let onEnd: () -> Void

    func makeUIView(context: Context) -> HostView { HostView() }

    func updateUIView(_ view: HostView, context: Context) {
        view.recognizer.onDown = onDown
        view.recognizer.onMove = onMove
        view.recognizer.onEnd = onEnd
    }

    static func dismantleUIView(_ view: HostView, coordinator: ()) {
        view.recognizer.view?.removeGestureRecognizer(view.recognizer)
    }

    final class HostView: UIView {
        let recognizer = ThreeFingerRecognizer()

        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            guard let window else { return }
            window.addGestureRecognizer(recognizer)
            // The editing-interaction override only applies from the responder chain.
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }
}
