import Foundation
import FetherCore

// Headless phone stand-in: connects like the app and publishes a scripted input
// pattern. Use it to test robot code (or the NT4 client) without an iPhone.
//
//   fether-cli [--host 127.0.0.1] [--name cli] [--seconds 5] [--pattern sweep|drive|hold|zero]
//                  [--drop-after S]   (exit abruptly after S seconds, no zero frame)
//                  [--mode teleop|auto] [--enable] [--ds]
//   --enable turns the robot on 0.3 s after each connect.
//   --ds also sends Driver Station packets, so it enables a Systemcore with no official DS.
//   Robot state and log lines are printed as they arrive.

var host = "127.0.0.1"
var name = "cli"
var seconds = 5.0
var pattern = "sweep"
var dropAfter: Double?
var mode = DriveMode.teleop
var enable = false
var actAsDS = false

var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--host": host = args.next() ?? host
    case "--name": name = args.next() ?? name
    case "--seconds": seconds = Double(args.next() ?? "") ?? seconds
    case "--pattern": pattern = args.next() ?? pattern
    case "--drop-after": dropAfter = Double(args.next() ?? "")
    case "--mode": mode = DriveMode(rawValue: args.next() ?? "") ?? mode
    case "--enable": enable = true
    case "--ds": actAsDS = true
    case "-h", "--help":
        print("usage: fether-cli [--host H] [--name N] [--seconds S] [--pattern sweep|drive|hold|zero] [--drop-after S] [--mode teleop|auto] [--enable] [--ds]")
        exit(0)
    default:
        FileHandle.standardError.write(Data("unknown argument \(a)\n".utf8)); exit(2)
    }
}

let session = DriveSession(host: host, deviceName: name, actAsDriverStation: actAsDS,
                           makeTransport: { SocketTransport() })
session.client.onLog = { print("[nt4] \($0)") }
var wasConnected = false // touched only on the client queue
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
session.onRobotState = { print("[robot state] \($0?.rawValue ?? "unknown")") }
var book = LogBook()
session.onRobotLog = { lines in
    // The robot republishes its whole ring; print only lines not seen before.
    let before = book.entries.count
    book.ingest(lines)
    for e in book.entries.dropFirst(before) { print("[robot log] \(e.level.label) \(e.text)") }
}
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
        // Sticks only, no buttons (button 1 is often bound to an automatic
        // action). Neutral for 0.3 s for the latch, then forward/back and
        // left/right on the left stick, with a gentle turn on the right stick.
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
        print("[cli] dropping without zero frame"); exit(3)
    }
}
DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
    session.suspend {
        print("[cli] done, heartbeat=\(session.heartbeatValue)")
        exit(0)
    }
}
dispatchMain()
