import CoreGraphics
import FetherCore

/// The fixed Fether gamepad. Raw values are robot button indices (0-based) and
/// match `GamepadManager`'s mapping, so the robot sees identical input from
/// the touch pad and a physical controller.
enum PadButton: Int, CaseIterable {
    case a, b, x, y, l1, r1, back, start, l3, r3, l2, r2

    static let count = 12

    var label: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l1: return "L1"
        case .r1: return "R1"
        case .back: return "Back"
        case .start: return "Start"
        case .l3: return "L3"
        case .r3: return "R3"
        case .l2: return "L2"
        case .r2: return "R2"
        }
    }
}

enum DPadDirection: String, CaseIterable {
    case up, right, down, left
}

/// Everything the gamepad graphic draws, from either input source.
struct PadState: Equatable {
    var buttons = [Bool](repeating: false, count: PadButton.count)
    var dpad: Set<DPadDirection> = []
    /// Unit-circle positions, up positive.
    var left: CGPoint = .zero
    var right: CGPoint = .zero

    func isPressed(_ b: PadButton) -> Bool { b.rawValue < buttons.count && buttons[b.rawValue] }

    /// A physical controller's snapshot, for the live mirror.
    init(snapshot s: InputSnapshot) {
        for (i, on) in s.buttons.prefix(PadButton.count).enumerated() { buttons[i] = on }
        if s.axes.count >= 4 {
            // Snapshot axes are WPILib convention (Y down positive).
            left = CGPoint(x: s.axes[0], y: -s.axes[1])
            right = CGPoint(x: s.axes[2], y: -s.axes[3])
        }
        switch s.pov {
        case 0: dpad = [.up]
        case 45: dpad = [.up, .right]
        case 90: dpad = [.right]
        case 135: dpad = [.down, .right]
        case 180: dpad = [.down]
        case 225: dpad = [.down, .left]
        case 270: dpad = [.left]
        case 315: dpad = [.up, .left]
        default: dpad = []
        }
    }

    init() {}
}
