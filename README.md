# Fether

Drive an FRC Systemcore robot from an iPhone: on-screen sticks and buttons, or a game controller plugged into the phone's USB port or paired over Bluetooth. The phone publishes driver input, a Teleop/Auto mode, and Enable/E-Stop requests to robot code over NetworkTables 4 (NT4), and shows the robot's state and log lines.

**The phone does not enable WPILib itself.** Systemcore's Driver Station link (MrcLib) has no public wire protocol, so the app cannot act as a real Driver Station. Instead the robot library (`FetherController`) gates driver input on the phone's Enable and mode, and your robot code runs from those (`isTeleop()`, `isAutonomous()`) instead of from `teleopPeriodic`. WPILib's own enabled state stays whatever the official Driver Station says.

Intended use: practice, outreach demos and pit testing. Not competition: FMS supports only the official Driver Station.

```
iPhone (Fether app) ──NT4 / WebSocket :5810──▶ Systemcore robot code ◀── enable/disable ── official Driver Station
```

## Repository layout

| Path | What it is |
| --- | --- |
| `ios/` | iPhone app (SwiftUI, iOS 17+). `project.yml` generates the Xcode project |
| `ios/Packages/FetherCore/` | Swift package: NT4 client, MessagePack codec, input model, layouts. No UIKit, so it builds and tests on macOS and Linux |
| `ios/Packages/FetherCore/Sources/fether-cli/` | Headless stand-in for the phone: publishes a scripted input pattern, for testing robot code without an iPhone |
| `robot/cpp/` | `FetherController` / `CommandFetherController` for C++ plus an example robot project (WPILib 2027.0.0-alpha-8) |
| `robot/java/` | The same for Java |
| `robot/python/` | The same for RobotPy 2027.0.0a8 |
| `tools/` | NT4 test server and a robot status watcher (Python, `pip install pyntcore`) |

## Wire format

The app publishes four topics at 50 Hz. Robot code never needs to read them directly; use `FetherController`.

| Topic | NT type | Content |
| --- | --- | --- |
| `/Fether/axes` | `double[]` | `[leftX, leftY, rightX, rightY]`, each -1 to 1. Y is negative when pushed forward, like `XboxController.getLeftY()` |
| `/Fether/buttons` | `boolean[]` | Up to 12, in layout order. Element 0 is button 1 |
| `/Fether/heartbeat` | `int` | Increments on every publish |
| `/Fether/source` | `string` | `touch` or `gamepad` |
| `/Fether/mode` | `string` | `teleop` or `auto` |
| `/Fether/enabled` | `boolean` | The driver's Enable request. Always false after a (re)connect |
| `/Fether/estop` | `boolean` | E-stop latch. Stays true until the driver clears it in the app |

The robot library publishes two topics back, which the app reads:

| Topic | NT type | Content |
| --- | --- | --- |
| `/Fether/robot/state` | `string` | `disabled`, `teleop`, `auto` or `estop`: what the robot is honoring right now |
| `/Fether/robot/log` | `string[]` | Newest 50 log lines, oldest first, each `<seq>\t<level>\t<text>` with level `debug`, `info`, `warn` or `error` |

The phone appears in NT viewers as `Fether-<driver name>`.

## Safety model

Five layers, each independent of the others:

1. **Robot-side watchdog.** If `heartbeat` has not changed for 250 ms, `isConnected()` goes false and every axis and button reads zero/false. Staleness is measured by robot-side receive time (an NT value listener, with a poll-time backstop), so it does not depend on the phone's clock or on how often robot code calls the library
2. **App lifecycle.** When the app leaves the foreground (call, notification shade, Control Center, app switch), it publishes zeros once, stops publishing and closes the socket
3. **Neutral latch.** After every (re)connect, and whenever the input device changes (controller plugged in, touch/controller switch), the app sends zeros until the driver's input has been neutral once. A stick or trigger held through a reconnect cannot move the robot
4. **Enable is explicit and short-lived.** The app publishes `enabled = false` after every (re)connect, when the app leaves the foreground, and when the mode changes; a missing `enabled` topic reads as disabled on the robot. The robot library returns zero for every axis and button unless the phone is connected, enabled and not e-stopped
5. **E-stop latches on the robot.** Once the robot sees `estop = true` it stays stopped through a stale or lost phone, and clears only when a connected phone reports `estop = false`. The app keeps its own latch across reconnects and asks for confirmation to clear it. E-stop is only as strong as the robot code that reads it: it is not a hardware cutoff, and it does not replace the official Driver Station's E-stop or the robot's physical e-stop

## Using it in robot code

Copy the `fether` folder for your language into your project. Swap it in for a gamepad:

```java
// Java
private final CommandFetherController phone = new CommandFetherController();
drive.arcadeDrive(-phone.getLeftY(), -phone.getRightX());
phone.button(1).whileTrue(intake.run());
```

```cpp
// C++
fether::CommandFetherController m_phone;
m_drive.ArcadeDrive(-m_phone.GetLeftY(), -m_phone.GetRightX());
m_phone.Button(1).WhileTrue(m_intake.Run());
```

```python
# Python
self.phone = CommandFetherController()
self.drive.arcade_drive(-self.phone.get_left_y(), -self.phone.get_right_x())
self.phone.button(1).while_true(self.intake.run())
```

Run your drive logic from the phone's state, because WPILib is not enabled by the phone:

```java
@Override public void robotPeriodic() {
  CommandScheduler.getInstance().run();
  if (phone.isTeleop()) drive.arcadeDrive(-phone.getLeftY(), -phone.getRightX());
  else drive.stopMotor();
}
// Commands: phone.autonomous().whileTrue(autoCommand);  phone.teleop(), phone.enabled(), phone.estopped()
phone.logInfo("Intake jammed");   // shows in the app's Robot log
```

**Commands bound to the phone must call `ignoringDisable(true)`** (`IgnoringDisable(true)` in C++, `ignoring_disable(True)` in Python). WPILib itself stays disabled, and the command scheduler cancels any command that does not run when disabled, so `phone.button(1).whileTrue(intake.run())` does nothing without it. Default commands have the same rule. The example projects show the pattern.

`FetherController` has no dependency beyond ntcore. `CommandFetherController` adds `button(n)` and `connected()` Triggers and needs the Commands V2 vendordep (C++/Java) or the `commands2` component (Python). API: `getRawAxis(int)`, `getRawButton(int)` (1-based; zero unless `isEnabled()`), `isConnected()`, `isEnabled()`, `isEstopped()`, `isTeleop()`, `isAutonomous()`, `getMode()`, `logDebug/logInfo/logWarn/logError(String)`, `getLeftX/LeftY/RightX/RightY()`, `getButtonCount()`, `getSource()`, `getMicrosSinceHeartbeat()`. Out-of-range indexes and short arrays read as zero; nothing throws.

The example projects drive arcade-style from the phone (button 1 = half speed) and publish `/FetherDemo/PhoneConnected`, `InputSource`, `HeartbeatAgeMs`, `MotorOutputs` and `RobotPose` for Elastic or AdvantageScope. They write motor outputs to variables, because WPILib 2027 has no built-in PWM motor classes: replace the two lambdas with your vendor's motor controllers.

### Building and testing the robot projects

C++ and Java need JDK 25 (the WPILib 2027 installer provides it). Set your team number in `.wpilib/wpilib_preferences.json` before deploying; builds work without one.

```bash
cd robot/java && ./gradlew build
```

```bash
cd robot/cpp && ./gradlew installSystemCoreToolchain && ./gradlew build
```

```bash
cd robot/python && python -m robotpy sync && python -m pytest tests && python -m robotpy sim
```

On Linux, RobotPy 2027 alpha wheels require glibc 2.41 (Ubuntu 25.04 or newer); macOS and Windows are unaffected.

## The iPhone app

### Build and run

```bash
brew install xcodegen
```

```bash
cd ios && xcodegen
```

Open `ios/Fether.xcodeproj`, select your team under Signing & Capabilities, change the bundle identifier (`com.boscostixs.Fether`) to one your team owns, and run on an iPhone. Distribution (TestFlight or App Store) is not set up yet.

### Connecting

Join the robot's Wi-Fi, then pick a preset in Settings:

| Preset | Address | Use |
| --- | --- | --- |
| Systemcore AP | `172.30.0.1` | Systemcore's built-in access point |
| This device | `localhost` | iOS Simulator with WPILib simulation on the same Mac |
| Custom | e.g. `192.168.1.20` | WPILib simulation on a Mac on the same LAN, or the robot on another network |

iOS asks for Local Network permission on first connect. If you decline, nothing connects: re-enable it under Settings › Privacy & Security › Local Network. The app shows a hint after 6 s of failed attempts. The status pill shows the round-trip time once connected.

### Enable, mode, E-stop and the log

A control bar sits under the status row:

- **Teleop / Auto** picks the mode. Changing it while enabled disables the robot; press Enable again.
- **ENABLE / DISABLE** turns driver input on or off. It is only available while connected and not e-stopped. Losing the connection, a reconnect, backgrounding the app, or a mode change all drop back to disabled.
- **E-STOP** is always available, even offline. It disables immediately and latches; **CLEAR E-STOP** asks for confirmation and leaves the robot disabled.
- The status chip shows what the robot reports. "Robot not reporting: update robot code" means it is not running the updated `fether` library; "Robot ignoring enable" means it reports `disabled` while you asked for enable.
- **Log** opens the robot log: lines from `phone.logInfo(...)` and the library's own events (phone connected or lost, enabled, mode, e-stop), plus the app's events. Options: minimum level, show or hide app events, pause, clear, auto-scroll, wrap, and Share to export as text.

### Touch controls

Landscape only. Two floating sticks (the base appears where your thumb lands) spring to zero on release. Up to 12 buttons sit in a configurable grid; each layout sets its name, columns, button labels and order, and stick dead zone, and is saved on the phone as JSON. Buttons give a light haptic tap.

### Game controllers (USB and Bluetooth)

Plug a controller into the iPhone's USB-C port (or Lightning through Apple's Lightning to USB 3 Camera Adapter), or pair it over Bluetooth. iOS recognizes these over either link: Xbox Wireless/Series, PlayStation DualSense and DualShock 4, Nintendo Switch Pro, and MFi controllers. When one connects, the touch sticks give way to a live view of the values being sent. A Settings toggle keeps the touch controls instead.

iOS gives apps no raw USB HID access, so a generic USB gamepad that iOS itself does not recognize (most DirectInput or "PC" pads) cannot be used by this or any App Store app. With several controllers connected, the one touched last drives.

Controller mapping (buttons 1-10 match WPILib `XboxController` numbering):

| Robot button | Xbox | PlayStation |
| --- | --- | --- |
| 1 | A | Cross |
| 2 | B | Circle |
| 3 | X | Square |
| 4 | Y | Triangle |
| 5 | LB | L1 |
| 6 | RB | R1 |
| 7 | View | Create/Share |
| 8 | Menu | Options |
| 9 | Left stick press | L3 |
| 10 | Right stick press | R3 |
| 11 | Left trigger past 50% | L2 past 50% |
| 12 | Right trigger past 50% | R2 past 50% |

## Testing without an iPhone

`fether-cli` runs the same Swift NT4 client as the app:

```bash
cd ios/Packages/FetherCore && swift build && swift test
```

```bash
.build/debug/fether-cli --host 127.0.0.1 --seconds 10 --pattern sweep
```

`--enable` enables the robot after connecting and `--mode auto` selects autonomous; `--estop-after S` latches an e-stop S seconds in. Robot state and log lines are printed as they arrive. `--pattern hold` holds full forward (the neutral latch keeps it at zero), `--drop-after S` kills the process mid-drive with no zero frame, to exercise the robot watchdog. `tools/watch_robot_status.py` prints the example robot's connection state as it changes.

## Verification status

| Component | How it was verified |
| --- | --- |
| FetherCore (NT4, MessagePack, time sync, reconnect, neutral latch, layouts) | 27 unit tests (including enable/e-stop on the wire and robot log decoding), including the NT4 spec's example frame; live against ntcore 2026.2.2 (Python) and the 2027.0.0-alpha-8 C++, Java and Python robot servers: NT4 4.1 negotiated, 50.0 Hz, 22 ms worst gap |
| C++ / Java / Python robot libraries | 7 / 6 / 6 tests against real alpha-8 ntcore, including a real-clock watchdog test; C++ also cross-compiled for Systemcore |
| End to end (each language) | Robot sim + `fether-cli`: connected within one loop; killing the client zeroes the robot 250-260 ms later |
| Enable / mode / E-stop / log (robot side) | Python 15 tests, C++ 13 tests (also re-run directly 15 times), Java 13 tests, all against real alpha-8 ntcore. Python example in WPILib sim driven by `fether-cli`: motors follow the sticks only while enabled, autonomous runs the demo command, e-stop latches, enable does not survive a reconnect |
| iOS app (`ios/Fether/`) | Compiles for the iOS Simulator with Xcode 27 (`xcodebuild`). **The UI has not been run or tapped through yet** (control bar, log view, E-stop, status chip). The same Swift client was exercised end to end through `fether-cli` |
| Systemcore hardware | Not yet tested (milestone 5) |

Findings from building against 2027 alpha-8 that affect any NT code: `wpi::nt::Now()`, `NetworkTablesJNI.now()` and `ntcore._now()` count **nanoseconds** (microseconds through 2026); and in a Java test JVM, NT listeners stop firing on instances created after another instance is closed (hence the watchdog's poll-time backstop).

## Open questions

- Systemcore's address on the robot radio network (verify on hardware; the AP default is `172.30.0.1`)
- Distribution: TestFlight for the team, or a public App Store release
