import Foundation
import FetherCore

// Headless phone stand-in: acts as the robot's Driver Station like the app does, and sends a
// scripted input pattern as an Xbox controller in slot 0. Use it to test robot code without
// an iPhone. Close the official Driver Station first: the robot listens to one at a time.
//
//   fether-cli [--host 127.0.0.1] [--seconds 5] [--pattern sweep|drive|hold|zero]
//              [--drop-after S]   (exit abruptly after S seconds, no disabled packet)
//              [--mode teleop|auto] [--enable]
//   --enable enables the robot 0.3 s after each connect.
//   --ds is accepted and ignored: the CLI always acts as the Driver Station now.
//   --name is accepted and ignored (it named the NT4 client).
//   Connection, robot state and robot console lines are printed as they arrive.

var host = "127.0.0.1"
var seconds = 5.0
var pattern = "sweep"
var dropAfter: Double?
var mode = DriveMode.teleop
var enable = false

var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--host": host = args.next() ?? host
    case "--name": _ = args.next()
    case "--seconds": seconds = Double(args.next() ?? "") ?? seconds
    case "--pattern": pattern = args.next() ?? pattern
    case "--drop-after": dropAfter = Double(args.next() ?? "")
    case "--mode": mode = DriveMode(rawValue: args.next() ?? "") ?? mode
    case "--enable": enable = true
    case "--ds": break
    case "-h", "--help":
        print("usage: fether-cli [--host H] [--seconds S] [--pattern sweep|drive|hold|zero] [--drop-after S] [--mode teleop|auto] [--enable]")
        exit(0)
    default:
        FileHandle.standardError.write(Data("unknown argument \(a)\n".utf8)); exit(2)
    }
}

let session = DriverStationSession(host: host)
session.onLog = { print("[ds] \($0)") }
var wasConnected = false // touched only on the session queue
session.onStateChange = { state in
    print("[state] \(state)")
    // `.connected` repeats with every RTT update; act only on the transition.
    // The session forces disabled on every (re)connect, so enable once the connection is up.
    if enable, state.isConnected, !wasConnected {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            var c = session.control.current
            c.enabled = true
            session.control.set(c)
        }
    }
    wasConnected = state.isConnected
}
var lastRobot: String?
session.onStatus = { s in
    let desc = "\(s.robotState.rawValue)\(s.codeRunning ? "" : " (no robot code)")\(s.eStopped ? " E-STOPPED" : "")"
        + (s.batteryVolts.map { String(format: ", %.1f V", $0) } ?? "")
    if desc != lastRobot { print("[robot] \(desc)"); lastRobot = desc }
}
session.onConsole = { level, text in print("[robot \(level.label)] \(text)") }
session.control.set(ControlState(mode: mode))

let start = Date()
let inputTimer = DispatchSource.makeTimerSource(queue: .global())
inputTimer.schedule(deadline: .now(), repeating: 0.02)
inputTimer.setEventHandler {
    let t = Date().timeIntervalSince(start)
    switch pattern {
    case "hold":
        session.input.set(InputSnapshot(axes: [0, -1, 0, 0], buttons: [true, false, false, false]))
    case "zero":
        session.input.set(.zero(buttonCount: 4, source: .touch))
    case "drive":
        // Sticks only, no buttons (button A is often bound to an automatic action).
        // Neutral for 0.3 s for the latch, then forward/back and left/right on the left
        // stick, with a gentle turn on the right stick.
        if t < 0.3 {
            session.input.set(.zero(buttonCount: 4, source: .touch))
        } else {
            let p = (t - 0.3) * 2 * .pi / 3
            session.input.set(InputSnapshot(axes: [0.5 * sin(p / 2), -sin(p), 0.3 * sin(p), 0],
                                            buttons: [false, false, false, false]))
        }
    default:
        // Neutral for the first 0.3 s (so the reconnect latch releases), then a slow sweep.
        if t < 0.3 {
            session.input.set(.zero(buttonCount: 4, source: .touch))
        } else {
            let v = sin((t - 0.3) * 2 * .pi / 2)
            session.input.set(InputSnapshot(axes: [v, -v, v / 2, -v / 2],
                                            buttons: [Int(t * 2) % 2 == 0, false, true, false]))
        }
    }
}
inputTimer.resume()
session.start()

if let dropAfter {
    DispatchQueue.global().asyncAfter(deadline: .now() + dropAfter) {
        print("[cli] dropping without a disabled packet"); exit(3)
    }
}
DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
    session.suspend {
        print("[cli] done")
        exit(0)
    }
}
dispatchMain()
