# Fether

Drive an FRC Systemcore robot from an iPhone, with no Driver Station laptop: on-screen sticks and buttons, or a game controller plugged into the phone's USB port or paired over Bluetooth. The phone publishes driver input, a Teleop/Auto mode, and Enable requests to robot code over NetworkTables 4 (NT4), and shows the robot's state and log lines.

**The phone is the Driver Station.** With **Act as Driver Station** on (Settings, on by default), the app also sends the Driver Station's own control packets to the Systemcore (UDP 1110), so Enable on the phone enables WPILib and the motor controllers exactly as the official Driver Station would: `teleopPeriodic`, the command scheduler and Phoenix all behave normally. The packet format was decoded from captures of the official Driver Station; see [Driver Station packets](#driver-station-packets). Turn the setting off to keep using the official Driver Station for enable; then the phone's Enable only gates its own input (see [Using it in robot code](#using-it-in-robot-code)).

Intended use: practice, outreach demos and pit testing. Not competition: FMS supports only the official Driver Station.

```
iPhone (Fether app) ──NT4 / WebSocket :5810──▶ Systemcore robot code
                    ──DS control / UDP :1110──▶ MrcCommDaemon ──▶ WPILib enable + CAN motor enable
```

## Getting started

What you need: a Systemcore robot running WPILib 2027 robot code (C++, Java or Python), an iPhone on iOS 17 or later, and a Mac with Xcode to build the app. No Driver Station laptop.

1. **Add Fether to your robot code.** Copy the `fether` folder for your language into your project: [`robot/cpp`](robot/cpp), [`robot/java`](robot/java) or [`robot/python`](robot/python) (`fether/` next to `robot.py`). Create one `CommandFetherController` and use it where you used your gamepad (`getLeftY()`, `button(1)`, and so on; see [Using it in robot code](#using-it-in-robot-code)). It reads zero unless the phone is connected and enabled, so leave the rest of your robot code as it is.
2. **Deploy** as usual (`./gradlew deploy`, or `robotpy deploy`).
3. **Build the app onto your iPhone.** On the Mac:
   ```bash
   brew install xcodegen
   cd ios && xcodegen && open Fether.xcodeproj
   ```
   In Xcode, select the Fether target, then under Signing & Capabilities pick your team and change the bundle identifier (`com.boscostixs.Fether`) to one your team owns, e.g. `org.team1234.Fether`. Plug in the iPhone and press Run. The first time, the iPhone asks you to trust the developer: Settings › General › VPN & Device Management.
4. **Connect.** Close the official Driver Station if it is open (the robot listens to one Driver Station at a time). Join the robot's Wi-Fi on the iPhone, open Fether, and in Settings pick the **Systemcore AP** preset, or a Custom host with the robot's address. Allow Local Network access when iOS asks. The status pill turns to the round-trip time when connected.
5. **Drive, wheels off the ground first.** Leave **Act as Driver Station** on (Settings, the default). Pick Teleop, then press ENABLE on the Drive tab, or hold the phone sideways and swipe up with three fingers. To disable, press DISABLE or touch the screen with three fingers. Check every mechanism moves the right way before putting the robot on the floor.

**If it doesn't move,** check in this order:

- The status pill: no round-trip time means no connection. Check the host and that the phone is on the robot's network, and Local Network access (Settings › Privacy & Security › Local Network › Fether).
- The **Log** tab: robot code's `phone.logInfo(...)` lines and the library's own events (phone connected, enabled, mode) show there. Log a reason from your robot code when something blocks driving; it is the fastest way to see what the robot thinks.
- The official Driver Station is still connected: close it. The robot ignores a second Driver Station.
- The robot state in the Drive tab stays "disabled" after ENABLE: is Act as Driver Station on? With it off, the official Driver Station must enable the robot.
- Motors don't respond but the robot reports enabled: a CAN or vendor problem, not Fether. Check the robot's own logs (on community Raspberry Pi Systemcore images with a CAN FD HAT, the bus may come up as CAN FD and go bus-off: put `can_s0=classic 1000000` in the robot's `/etc/can_bus_mode` and reboot).

## Repository layout

| Path | What it is |
| --- | --- |
| `ios/` | iPhone app (SwiftUI, iOS 17+). `project.yml` generates the Xcode project |
| `ios/Packages/FetherCore/` | Swift package: NT4 client, MessagePack codec, input model. No UIKit, so it builds and tests on macOS and Linux |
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
| `/Fether/buttons` | `boolean[]` | 12, in a fixed Xbox order for touch and game controllers alike: A, B, X, Y, L1/LB, R1/RB, Back, Start, L3, R3, L2/LT, R2/RT. Element 0 is button 1. The touch pad has no Back, Start, L3 or R3 and sends them false |
| `/Fether/pov` | `int` | D-pad as a WPILib POV angle: 0 up, 90 right, 180 down, 270 left, diagonals 45/135/225/315, -1 released. Read it with `getPOV()` (`get_pov()` in Python) or the `POVUp/Right/Down/Left` triggers on the command controller. A robot library that predates this topic ignores it |
| `/Fether/heartbeat` | `int` | Increments on every publish |
| `/Fether/source` | `string` | `touch` or `gamepad` |
| `/Fether/mode` | `string` | `teleop` or `auto` |
| `/Fether/enabled` | `boolean` | The driver's Enable request. Always false after a (re)connect |

The robot library publishes two topics back, which the app reads:

| Topic | NT type | Content |
| --- | --- | --- |
| `/Fether/robot/state` | `string` | `disabled`, `teleop` or `auto`: what the robot is honoring right now |
| `/Fether/robot/log` | `string[]` | Newest 50 log lines, oldest first, each `<seq>\t<level>\t<text>` with level `debug`, `info`, `warn` or `error` |
| `/Fether/robot/battery` | `double` | Battery volts from `RobotController.getBatteryVoltage()`, rounded to 0.01 and republished at most twice a second while a phone is connected. Override with `setBatteryVoltageSupplier` (`SetBatteryVoltageSource` in C++, `set_battery_voltage_supplier` in Python). The app shows `--` when a robot library doesn't publish it |

The phone appears in NT viewers as `Fether-<driver name>`.

### Driver Station packets

With Act as Driver Station on, the app sends this 32-byte packet to the robot's UDP port 1110 on every tick (`DriverStationPacket` in FetherCore). It is the packet the official Driver Station 2027.0.0-alpha-8 sends; the encoder reproduces captured packets byte for byte, and each field below was confirmed against `MrcCommDaemon`'s own decode log on a Systemcore (Limelight OS 2027.0.0-beta15).

| Bytes | Content |
| --- | --- |
| 0-1 | Sequence number, big endian |
| 2 | `0x02` |
| 3 | Control flags: `0x02` always, `0x04` **Enabled**, `0x08` FMS attached, `0x10` timed match, `0x01` changes the mode |
| 4 | Mode in bits 5-6 (`0x20` auto, `0x40` teleop, `0x60` utility) plus request bits: `0x04` restarts robot code, `0x08` **reboots the Systemcore**. Fether never sets the request bits |
| 5-14 | Zero |
| 15 | `0x02` |
| 16-23 | Sender timestamp, microseconds, big endian |
| 24-27 | Zero |
| 28-31 | CRC-32C of bytes 0-27, little endian. The daemon drops packets that fail it |

Enabled goes out only on ticks where the phone's Enable is on and the NT4 publish of the same tick succeeded. The daemon disables the robot 125 ms after the last packet, and while one sender is active it ignores any other ("Blocking colliding packet"), so the phone and an official Driver Station cannot both drive the robot; close one of them.

## Safety model

Five layers, each independent of the others:

1. **Robot-side watchdog.** If `heartbeat` has not changed for 250 ms, `isConnected()` goes false and every axis and button reads zero/false. Staleness is measured by robot-side receive time (an NT value listener, with a poll-time backstop), so it does not depend on the phone's clock or on how often robot code calls the library
2. **App lifecycle.** When the app leaves the foreground (call, notification shade, Control Center, app switch), it publishes zeros once, stops publishing and closes the socket
3. **Neutral latch.** After every (re)connect, and whenever the input device changes (controller plugged in, touch/controller switch), the app sends zeros until the driver's input has been neutral once. A stick or trigger held through a reconnect cannot move the robot
4. **The Systemcore's own Driver Station timeout.** With Act as Driver Station on, `MrcCommDaemon` disables WPILib and the CAN motor heartbeat 125 ms after the phone's last control packet, whatever robot code does. Measured on hardware: killing the phone mid-drive left the robot disabled within 0.5 s, wheels coasting to a stop
5. **Enable is explicit and short-lived.** The app publishes `enabled = false` after every (re)connect, when the app leaves the foreground, and when the mode changes; a missing `enabled` topic reads as disabled on the robot. The robot library returns zero for every axis and button unless the phone is connected and enabled. Disable is the only stop: there is no e-stop latch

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

With Act as Driver Station on, WPILib is enabled by the phone, so normal robot code works: `teleopPeriodic`, default commands and button bindings run as they would with the official Driver Station, and `FetherController` is just a gamepad that reads zero unless the phone is connected and enabled.

With the setting off, the official Driver Station owns WPILib's enabled state, so run your drive logic from the phone's state instead:

```java
@Override public void robotPeriodic() {
  CommandScheduler.getInstance().run();
  if (phone.isTeleop()) drive.arcadeDrive(-phone.getLeftY(), -phone.getRightX());
  else drive.stopMotor();
}
// Commands: phone.autonomous().whileTrue(autoCommand);  phone.teleop(), phone.enabled()
phone.logInfo("Intake jammed");   // shows in the app's Robot log
```

**With the setting off, commands bound to the phone must call `ignoringDisable(true)`** (`IgnoringDisable(true)` in C++, `ignoring_disable(True)` in Python). WPILib itself stays disabled, and the command scheduler cancels any command that does not run when disabled, so `phone.button(1).whileTrue(intake.run())` does nothing without it. Default commands have the same rule. The example projects show the pattern.

`FetherController` has no dependency beyond ntcore. `CommandFetherController` adds `button(n)` and `connected()` Triggers and needs the Commands V2 vendordep (C++/Java) or the `commands2` component (Python). API: `getRawAxis(int)`, `getRawButton(int)` (1-based; zero unless `isEnabled()`), `isConnected()`, `isEnabled()`, `isTeleop()`, `isAutonomous()`, `getMode()`, `logDebug/logInfo/logWarn/logError(String)`, `getLeftX/LeftY/RightX/RightY()`, `getButtonCount()`, `getSource()`, `getMicrosSinceHeartbeat()`. Out-of-range indexes and short arrays read as zero; nothing throws.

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

### Two orientations

Hold the phone **sideways for the controller** and **upright for the panel**. Rotating never changes enable state.

**Controller (landscape).** A fixed gamepad: D-pad, L1/L2 and R1/R2, two stick pads and A/B/X/Y. A stick's neutral point is wherever your thumb lands in its pad, and it springs back to zero on release. The bottom-left corner shows the link, round-trip time and robot battery. The bottom-right corner shows the mode (TELEOP or AUTO) and a controller icon when a game controller is driving.

- **Enable:** put three fingers down anywhere and swipe up. The green glow rises with your fingers and commits at about half the screen height. Lifting early cancels.
- **Disable:** touch the screen with three fingers. It disables the moment the third finger lands.
- The screen edge glows with the state: **blue** no link (pulsing while connecting), **red** connected and disabled, **amber** enable requested but the robot hasn't confirmed, **green** enabled. The status text and mark say the same thing, so color is never the only cue.
- Enable is a rising double tap and disable is one heavy thud, so you can feel which happened without looking.
- A tutorial shows the gestures the first time; replay it from Settings.

**Panel (portrait).** Three tabs:

- **Drive:** ENABLE and DISABLE side by side (the one in effect is lit), Teleop / Auto, what the robot reports, link, battery and host, and the connected game controller with a live view of its input. Changing mode while enabled disables the robot; enable again.
- **Log:** lines from `phone.logInfo(...)` and the library's own events (phone connected or lost, enabled, mode), plus the app's events. Minimum level, app events on or off, wrap, pause, clear and Share.
- **Settings:** host presets or a custom address, driver name, stick dead zone, control-press haptics, replay the gesture tutorial, and version info.

In portrait the touch pad isn't on screen, so touch input reads neutral; a game controller still drives. Losing the connection, a reconnect, locking the phone, switching apps, or a mode change all drop back to disabled.

### Game controllers (USB and Bluetooth)

Plug a controller into the iPhone's USB-C port (or Lightning through Apple's Lightning to USB 3 Camera Adapter), or pair it over Bluetooth. iOS recognizes these over either link: Xbox Wireless/Series, PlayStation DualSense and DualShock 4, Nintendo Switch Pro, and MFi controllers. A connected controller always drives: the on-screen pad becomes a live mirror of it, and touch comes back when it disconnects.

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
| POV | D-pad | D-pad |

The Home/Guide button is reserved by iOS and is never delivered to apps.

## Testing without an iPhone

`fether-cli` runs the same Swift NT4 client as the app:

```bash
cd ios/Packages/FetherCore && swift build && swift test
```

```bash
.build/debug/fether-cli --host 127.0.0.1 --seconds 10 --pattern sweep
```

`--enable` enables the robot after connecting and `--mode auto` selects autonomous. Robot state and log lines are printed as they arrive. `--pattern hold` holds full forward (the neutral latch keeps it at zero), `--drop-after S` kills the process mid-drive with no zero frame, to exercise the robot watchdog. `tools/watch_robot_status.py` prints the example robot's connection state as it changes.

## Verification status

| Component | How it was verified |
| --- | --- |
| FetherCore (NT4, MessagePack, time sync, reconnect, neutral latch) | 28 unit tests (including enable on the wire, robot log and battery decoding), including the NT4 spec's example frame; live against ntcore 2026.2.2 (Python) and the 2027.0.0-alpha-8 C++, Java and Python robot servers: NT4 4.1 negotiated, 50.0 Hz, 22 ms worst gap |
| C++ / Java / Python robot libraries | 7 / 6 / 6 tests against real alpha-8 ntcore, including a real-clock watchdog test; C++ also cross-compiled for Systemcore |
| End to end (each language) | Robot sim + `fether-cli`: connected within one loop; killing the client zeroes the robot 250-260 ms later |
| Enable / mode / log / battery (robot side) | C++ 13 test cases and Java 14 tests pass, including battery publishing. Python 17 tests pass against RobotPy 2027.0.0a7 ntcore (in the 2026dev robot project), including a failing battery source not breaking input. The earlier live runs (Python example in WPILib sim driven by `fether-cli`) predate the removal and should be repeated |
| iOS app (`ios/Fether/`) | Builds for the Simulator and an iPhone 16 Pro. Screenshots checked on iPhone SE (Simulator): portrait panel; landscape controller in coach, disabled and enabled states. Installed and launched on a physical iPhone. **Not yet verified by hand:** the three-finger gestures, haptics, real rotation, the gamepad mirror, and a live robot connection |
| Systemcore hardware (Pi 5 community image, Limelight OS 2027.0.0-beta15, RobotPy 2027.0.0a7, swerve on Phoenix 6 26.70) | The iPhone app (iPhone 16 Pro) with Act as Driver Station, no official Driver Station: enabled and drove the robot, wheels up. `fether-cli --ds` on the same robot: encoders measured 0.93 m/s against a 1.0 m/s cap, and killed mid-drive with no zero frame the robot was disabled within 0.5 s. Driver Station packet encoder: 4 tests against captured packets. **Not yet verified:** Auto mode on hardware, driving on the floor, an official (non-Pi) Systemcore |

Findings from building against 2027 alpha-8 that affect any NT code: `wpi::nt::Now()`, `NetworkTablesJNI.now()` and `ntcore._now()` count **nanoseconds** (microseconds through 2026); and in a Java test JVM, NT listeners stop firing on instances created after another instance is closed (hence the watchdog's poll-time backstop).

## Open questions

- Systemcore's address on the robot radio network (verify on hardware; the AP default is `172.30.0.1`)
- The Driver Station packet comes from an alpha Driver Station and a beta Systemcore image; a later release may change it. If Enable stops working after an update, capture the official Driver Station again and compare with the table above
- Bytes 2, 15 and the `0x02` control flag are sent as the official Driver Station sends them; their meaning is not known
- Distribution: TestFlight for the team, or a public App Store release
