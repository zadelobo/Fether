# PhoneDrive

Drive an FRC Systemcore robot from an iPhone: on-screen sticks and buttons, or a game controller plugged into the phone's USB port or paired over Bluetooth. The phone publishes driver input to robot code over NetworkTables 4 (NT4). The official 2027 FIRST Driver Station stays the only thing that enables and disables the robot.

Intended use: practice, outreach demos and pit testing. Not competition: FMS supports only the official Driver Station.

```
iPhone (PhoneDrive app) ──NT4 / WebSocket :5810──▶ Systemcore robot code ◀── enable/disable ── official Driver Station
```

## Repository layout

| Path | What it is |
| --- | --- |
| `ios/` | iPhone app (SwiftUI, iOS 17+). `project.yml` generates the Xcode project |
| `ios/Packages/PhoneDriveCore/` | Swift package: NT4 client, MessagePack codec, input model, layouts. No UIKit, so it builds and tests on macOS and Linux |
| `ios/Packages/PhoneDriveCore/Sources/phonedrive-cli/` | Headless stand-in for the phone: publishes a scripted input pattern, for testing robot code without an iPhone |
| `robot/cpp/` | `PhoneController` / `CommandPhoneController` for C++ plus an example robot project (WPILib 2027.0.0-alpha-8) |
| `robot/java/` | The same for Java |
| `robot/python/` | The same for RobotPy 2027.0.0a8 |
| `tools/` | NT4 test server and a robot status watcher (Python, `pip install pyntcore`) |

> **Keep "onedrive" out of the checkout path.** GradleRIO refuses to build any project whose path contains `onedrive` (case-insensitive), and "Ph**oneDrive**" matches. Clone into `phone-drive`, not `PhoneDrive`.

## Wire format

The app publishes four topics at 50 Hz. Robot code never needs to read them directly; use `PhoneController`.

| Topic | NT type | Content |
| --- | --- | --- |
| `/PhoneDrive/axes` | `double[]` | `[leftX, leftY, rightX, rightY]`, each -1 to 1. Y is negative when pushed forward, like `XboxController.getLeftY()` |
| `/PhoneDrive/buttons` | `boolean[]` | Up to 12, in layout order. Element 0 is button 1 |
| `/PhoneDrive/heartbeat` | `int` | Increments on every publish |
| `/PhoneDrive/source` | `string` | `touch` or `gamepad` |

The phone appears in NT viewers as `PhoneDrive-<driver name>`.

## Safety model

Four layers, each independent of the others:

1. **Robot-side watchdog.** If `heartbeat` has not changed for 250 ms, `isConnected()` goes false and every axis and button reads zero/false. Staleness is measured by robot-side receive time (an NT value listener, with a poll-time backstop), so it does not depend on the phone's clock or on how often robot code calls the library
2. **App lifecycle.** When the app leaves the foreground (call, notification shade, Control Center, app switch), it publishes zeros once, stops publishing and closes the socket
3. **Neutral latch.** After every (re)connect, and whenever the input device changes (controller plugged in, touch/controller switch), the app sends zeros until the driver's input has been neutral once. A stick or trigger held through a reconnect cannot move the robot
4. **The official Driver Station** still owns enable/disable and E-stop

## Using it in robot code

Copy the `phonedrive` folder for your language into your project. Swap it in for a gamepad:

```java
// Java
private final CommandPhoneController phone = new CommandPhoneController();
drive.arcadeDrive(-phone.getLeftY(), -phone.getRightX());
phone.button(1).whileTrue(intake.run());
```

```cpp
// C++
phonedrive::CommandPhoneController m_phone;
m_drive.ArcadeDrive(-m_phone.GetLeftY(), -m_phone.GetRightX());
m_phone.Button(1).WhileTrue(m_intake.Run());
```

```python
# Python
self.phone = CommandPhoneController()
self.drive.arcade_drive(-self.phone.get_left_y(), -self.phone.get_right_x())
self.phone.button(1).while_true(self.intake.run())
```

`PhoneController` has no dependency beyond ntcore. `CommandPhoneController` adds `button(n)` and `connected()` Triggers and needs the Commands V2 vendordep (C++/Java) or the `commands2` component (Python). API: `getRawAxis(int)`, `getRawButton(int)` (1-based), `isConnected()`, `getLeftX/LeftY/RightX/RightY()`, `getButtonCount()`, `getSource()`, `getMicrosSinceHeartbeat()`. Out-of-range indexes and short arrays read as zero; nothing throws.

The example projects drive arcade-style from the phone (button 1 = half speed) and publish `/PhoneDriveDemo/PhoneConnected`, `InputSource`, `HeartbeatAgeMs`, `MotorOutputs` and `RobotPose` for Elastic or AdvantageScope. They write motor outputs to variables, because WPILib 2027 has no built-in PWM motor classes: replace the two lambdas with your vendor's motor controllers.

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

Open `ios/PhoneDrive.xcodeproj`, select your team under Signing & Capabilities, change the bundle identifier (`org.frc.phonedrive.app`) to one your team owns, and run on an iPhone. Distribution (TestFlight or App Store) is not set up yet.

### Connecting

Join the robot's Wi-Fi, then pick a preset in Settings:

| Preset | Address | Use |
| --- | --- | --- |
| Systemcore AP | `172.30.0.1` | Systemcore's built-in access point |
| This device | `localhost` | iOS Simulator with WPILib simulation on the same Mac |
| Custom | e.g. `192.168.1.20` | WPILib simulation on a Mac on the same LAN, or the robot on another network |

iOS asks for Local Network permission on first connect. If you decline, nothing connects: re-enable it under Settings › Privacy & Security › Local Network. The app shows a hint after 6 s of failed attempts. The status pill shows the round-trip time once connected.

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

`phonedrive-cli` runs the same Swift NT4 client as the app:

```bash
cd ios/Packages/PhoneDriveCore && swift build && swift test
```

```bash
.build/debug/phonedrive-cli --host 127.0.0.1 --seconds 10 --pattern sweep
```

`--pattern hold` holds full forward (the neutral latch keeps it at zero), `--drop-after S` kills the process mid-drive with no zero frame, to exercise the robot watchdog. `tools/watch_robot_status.py` prints the example robot's connection state as it changes.

## Verification status

| Component | How it was verified |
| --- | --- |
| PhoneDriveCore (NT4, MessagePack, time sync, reconnect, neutral latch, layouts) | 21 unit tests, including the NT4 spec's example frame; live against ntcore 2026.2.2 (Python) and the 2027.0.0-alpha-8 C++, Java and Python robot servers: NT4 4.1 negotiated, 50.0 Hz, 22 ms worst gap |
| C++ / Java / Python robot libraries | 7 / 6 / 6 tests against real alpha-8 ntcore, including a real-clock watchdog test; C++ also cross-compiled for Systemcore |
| End to end (each language) | Robot sim + `phonedrive-cli`: connected within one loop; killing the client zeroes the robot 250-260 ms later |
| iOS app UI (`ios/PhoneDrive/`) | **Not yet compiled**: written without access to Xcode. Expect small fixes on first build |
| Systemcore hardware | Not yet tested (milestone 5) |

Findings from building against 2027 alpha-8 that affect any NT code: `wpi::nt::Now()`, `NetworkTablesJNI.now()` and `ntcore._now()` count **nanoseconds** (microseconds through 2026); and in a Java test JVM, NT listeners stop firing on instances created after another instance is closed (hence the watchdog's poll-time backstop).

## Open questions

- Systemcore's address on the robot radio network (verify on hardware; the AP default is `172.30.0.1`)
- Distribution: TestFlight for the team, or a public App Store release
