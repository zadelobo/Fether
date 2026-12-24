<p align="center">
  <a href="https://fether.zadelobo.com"><img src="branding/readme/banner.png" alt="Fether: Driver Station, at the palm of your hand." width="100%"></a>
</p>

<p align="center">
  <a href="https://apps.apple.com/app/fether-robot-control/id6848372530"><img src="branding/readme/app-store-badge.svg" alt="Download on the App Store" height="48"></a>
</p>

<p align="center">
  <a href="https://fether.zadelobo.com">Website</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#using-it-in-robot-code">Robot code</a> ·
  <a href="#safety-model">Safety model</a> ·
  <a href="#driver-station-protocol">Protocol</a> ·
  <a href="https://github.com/zadelobo/Fether/issues">Issues</a>
</p>

<p align="center">
  <a href="https://github.com/zadelobo/Fether/releases/latest"><img src="https://img.shields.io/github/v/release/zadelobo/Fether?style=flat-square&labelColor=16181D&color=FF9900" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-FF9900?style=flat-square&labelColor=16181D" alt="iOS 17 or later">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/zadelobo/Fether?style=flat-square&labelColor=16181D&color=FF9900" alt="Apache 2.0 license"></a>
</p>

Drive an FRC Systemcore robot from an iPhone, with no Driver Station laptop: on-screen sticks and buttons, or a game controller plugged into the phone's USB port or paired over Bluetooth.

**The phone is the Driver Station.** Fether speaks the official 2027 FIRST Driver Station protocol to the Systemcore, so robot code needs no changes: Enable on the phone enables WPILib and the motor controllers exactly as the Driver Station laptop would, the phone appears as an Xbox controller on port 0 (`XboxController(0)`, `CommandXboxController(0)`), and the robot's prints, warnings and errors show in the app's Log tab. Teleop and autonomous both work. The protocol was decoded from captures of the official Driver Station; see [Driver Station protocol](#driver-station-protocol).

Intended use: practice, outreach demos and pit testing. Not competition: FMS supports only the official Driver Station.

```
iPhone (Fether app) ──control + joystick / UDP :1110──▶ MrcCommDaemon ──▶ WPILib (enable, mode, XboxController 0) + CAN motor enable
                    ◀──status: state, battery, RTT ───
                    ──descriptor / TCP :1740─────────▶
                    ◀──console: prints, warnings ─────
```

## Getting started

What you need: a Systemcore robot running WPILib 2027 robot code (C++, Java or Python), and an iPhone on iOS 17 or later. No Driver Station laptop, and nothing to add to your robot code.

1. **Robot code:** read the driver's controller as port 0, as you would with the official Driver Station (see [Using it in robot code](#using-it-in-robot-code)). Deploy as usual.
2. **Install the app** from the [App Store](https://apps.apple.com/app/fether-robot-control/id6848372530). To build it yourself instead, see [Build and run](#build-and-run).
3. **Connect.** Close the official Driver Station if it is open (the robot listens to one Driver Station at a time). Join the robot's Wi-Fi on the iPhone, open Fether, and in Settings pick the **Systemcore AP** preset, or a Custom host with the robot's address. Allow Local Network access when iOS asks. The status pill turns to the round-trip time when connected.
4. **Drive, wheels off the ground first.** Pick Teleop (or Auto), then press ENABLE on the Drive tab, or hold the phone sideways and swipe up with three fingers. To disable, press DISABLE or touch the screen with three fingers. Check every mechanism moves the right way before putting the robot on the floor.

**If it doesn't move,** check in this order:

- The status pill: no round-trip time means no connection. Check the host and that the phone is on the robot's network, and Local Network access (Settings › Privacy & Security › Local Network › Fether).
- The Wi-Fi line under the status is amber: tap it to see why. It names the problem (Wi-Fi off or not joined, the wrong network, or a connection setting that doesn't fit the network the phone is on) and, where it can, offers a one-tap fix. Fether remembers the last five networks the robot was driven on, and when changing a setting wouldn't help, the fix rejoins them, most recent first, skipping any that don't fit the current Team Info and connection. The first time it rejoins a network it asks for the password, because iOS doesn't share the ones saved in iOS Settings, and keeps it in the phone's Keychain once the join works. iOS confirms each join. **Find Robot Wi-Fi** is there for a robot this phone doesn't know yet, or when the known ones can't be joined. On iOS 18 and later it opens Apple's picker of nearby networks whose names start with your team number, `FRC-` or `SYSTEMCORE`, robot radios first (iOS doesn't let apps list every network). Closing it goes back to the main screen. On iOS 17, or if the picker can't open, enter how the name starts and the password instead.
- The Drive tab says "No Robot Code": the robot program isn't running (crashed, or still starting). The **Log** tab shows its output, including tracebacks.
- The official Driver Station is still connected: close it. The robot ignores a second Driver Station until the first has been silent for 5 s.
- Robot code reads the wrong buttons: WPILib 2027 numbers buttons from 0, and the D-pad is buttons 11-14 (see the [controller mapping](#game-controllers-usb-and-bluetooth)).
- Motors don't respond but the robot reports enabled: a CAN or vendor problem, not Fether. Check the robot's own logs (on community Raspberry Pi Systemcore images with a CAN FD HAT, the bus may come up as CAN FD and go bus-off: put `can_s0=classic 1000000` in the robot's `/etc/can_bus_mode` and reboot).
- The robot was e-stopped by the official Driver Station (spacebar): the Systemcore keeps the e-stop until its daemon restarts (`sudo systemctl restart mrccomm`, or reboot). Fether never sends e-stop.

## Repository layout

| Path | What it is |
| --- | --- |
| `ios/` | iPhone app (SwiftUI, iOS 17+). `project.yml` generates the Xcode project |
| `ios/Packages/FetherCore/` | Swift package: the Driver Station protocol (`DSProtocol`, `DSConsole`), `DriverStationSession`, and the input model. No UIKit, so it builds and tests on macOS and Linux |
| `ios/Packages/FetherCore/Sources/fether-cli/` | Headless stand-in for the phone: acts as the Driver Station and sends a scripted input pattern, for testing robot code without an iPhone |
| `worker/` | Cloudflare Worker and D1 schema for the adoption counter (see Adoption counting) |

## Driver Station protocol

The phone speaks the official 2027 FIRST Driver Station protocol to the Systemcore's `MrcCommDaemon`, so the robot treats it exactly like the Driver Station laptop. It was decoded on 2026-12-10 from captures of Driver Station **2027.0.0-alpha-8** (macOS) talking to a Pi 5 Systemcore image (Limelight OS 2027.0.0-beta15, RobotPy 2027.0.0a7), then checked field by field: against what WPILib on the robot reported (a probe robot program), against the daemon's own decode log ("Control Data Changed: Enabled, Mode, EStop, ..."), and by sending crafted packets and watching both. **Confirmed** fields were checked that way; **inferred** ones were seen in captures but their meaning was not proven. Captured fixtures, with their decoded values, are in `ios/Packages/FetherCore/Tests/FetherCoreTests/Fixtures/ds_captures.json`.

Two connections: UDP 1110 for control and status, 50 Hz each way, and TCP 1740 for the console stream and joystick descriptors. Robot code is not involved: the daemon hands everything to WPILib.

### Control packet: DS to robot, UDP 1110, every 20 ms

| Bytes | Content | |
| --- | --- | --- |
| 0-1 | Sequence number, big endian | confirmed |
| 2 | `0x02` | inferred (version) |
| 3 | Control: bits 0-1 **mode** (`1` auto, `2` teleop, `3` utility, `0` none), `0x04` **Enabled**, `0x08` FMS attached, `0x10` timed match, `0x80` **e-stop**. E-stop latches in the daemon until it restarts (`systemctl restart mrccomm`); restarting robot code does not clear it | confirmed |
| 4 | The official DS sends `0x40` (bits 5-6 have no visible effect). `0x04` **restarts robot code**, `0x08` **reboots the Systemcore** | `0x40` inferred; request bits confirmed earlier |
| 5-14 | Zero | |
| 15 | `0x02` (the DS sends `0x00` in its first few packets) | inferred |
| 16-23 | Sender timestamp, microseconds, big endian | confirmed |
| 24-27 | CRC-32C of the tagged body (byte 32 on), little endian; zero-body CRC is 0 | confirmed |
| 28-31 | CRC-32C of bytes 0-27, little endian. The daemon drops packets that fail either CRC | confirmed |
| 32... | Tags, each `[length][id][payload]` with length counting id + payload | confirmed |

Tags in the control packet:

- **`0x2c` joystick**, one per joystick, in slot order (the first is port 0): `[axis mask][int16 BE per set bit][touchpad count][touchpad records][button bytes]`. Axis values are value × 32767, read back by WPILib as value / 32767 clamped to ±1 (triggers 0 to 1). The touchpad count byte gives the number of 4-byte records that follow (a DualSense sends 2, zero-filled; values above 2 make the daemon drop the joystick). Every remaining byte carries 4 buttons, most significant byte first: high nibble = buttons available, low nibble = pressed, so the last byte is buttons 0-3. WPILib's available-buttons mask and maximum index follow from the high nibbles. All confirmed by sending crafted values. A gamepad's D-pad is sent as buttons, not POVs; how POVs are encoded is not known
- **`0x32` time**, every 0.5 s: 8 bytes, the DS's microsecond clock. The robot echoes it in status tag `0x33`, which gives the round-trip time. Confirmed

### Status packet: robot to DS, UDP 1110, one reply per control packet

| Bytes | Content | |
| --- | --- | --- |
| 0-1 | Sequence number of the control packet it answers | confirmed |
| 2 | `0x02` | |
| 3 | The daemon's effective control byte (same bits as above; e-stop stays set while latched; FMS and timed match are not echoed) | confirmed |
| 4 | Status: `0x20` robot code running (`0x00` with no robot program); `0x40` and `0x01` also set while running | `0x20` confirmed, others inferred |
| 15 | The control byte as robot code last acknowledged it (`0x00` with no program) | confirmed |
| 16-19 | CRC-32C of the body (byte 24 on), little endian | confirmed |
| 20-23 | CRC-32C of bytes 0-19, little endian | confirmed |
| 24... | Tags, same framing | confirmed |

Status tags: `0x33` time echo (the echoed `0x32` value, then the robot's estimate of DS time), confirmed; `0x35` battery, first 16 bits big endian in millivolts (it reads 7.9-10.6 V on the test robot and sags when the motor controllers boot), checked by hand against a meter; this Pi image has no battery sense in WPILib, so it could not be checked against `RobotController.getBatteryVoltage()`; `0x34` CPU % (float) and memory totals, and `0x37` an 8-byte signed value of a few milliseconds, both inferred and unused.

### Console and descriptors: TCP 1740

Each message is `[u16 length BE][tag][payload]`, length counting tag + payload; an empty message is a keepalive, sent every 2 s by both sides.

| Tag | Direction | Content | |
| --- | --- | --- | --- |
| `0x12` | DS to robot | Joystick descriptors: `[count]`, then per joystick in slot order `[isGamepad][gamepadType][supportedOutputs][name length][name]` (the `MRC_JoystickDescriptor` fields in WPILib's `mrclib/DsComms.h`; `gamepadType` is `GenericHID.HIDType`, outputs the `SupportedOutputs` bits). Count 0 clears them; a count that doesn't match is ignored. Descriptors stay on the robot after the DS leaves | confirmed |
| `0x1b` | DS to robot | `0x02`, every 10 s | inferred (liveness) |
| `0x0c` | robot to DS | Print: `[f32 robot time][u16 sequence][UTF-8 text]`, one line per message. Unicode and lines over 1 KB arrive intact | confirmed |
| `0x0b` | robot to DS | Warning or error: `[f32 time][u16 sequence][u16][i32 code][u8 flags][u16 length + details][u16 length + location][u16 length + call stack]`; flags bit 0 = error | layout confirmed; error bit inferred (RobotPy 2027.0.0a7 sends `reportError` as a warning) |
| `0x17` | robot to DS | Alert text: `[u64 alert id][text]`, e.g. "Joystick axis 6 on port 0 not available" | confirmed |
| `0x18`, `0x19` | robot to DS | Alert state and alert name (`DriverStation/1/joystick0AxisUnavailable`) | inferred |
| `0x1a`, `0x1c`, `0x13`, `0x15` | robot to DS | Terminal control text, version info ("WPILib 2027.0.0a7 (Python)"), and two unknown | inferred |

Print and warning sequence numbers are separate counters owned by the daemon: they keep counting across TCP reconnects and robot-code restarts, so the app deduplicates by them. Lines printed while no DS is connected are mostly not replayed.

### Daemon behavior

- **125 ms watchdog**: 125 ms after the last control packet the daemon disables the motor controllers ("Watchdog timeout in daemon"). Measured: with `fether-cli` killed mid-drive, the drive motor's output went to 0 V within 0.17-0.21 s (three runs, ±0.1 s sampling) and the wheel stopped within 0.3 s
- **5 s disconnect**: WPILib's `isEnabled()` and `isDSAttached()` stay true until 5 s after the last packet, and **joystick values are never zeroed**: robot code keeps reading the last values. The motor cut-off above is what stops the robot, so robot code that does something besides driving CAN motors when "enabled" sees a 5 s window
- **One Driver Station at a time**: a packet from a different source address or port is dropped ("Blocking colliding packet") until the current sender has been silent for 5 s. Fether always sends from UDP port 1150, so a restarted app takes over at once
- **Robot-code restarts keep Enabled**: the daemon keeps a robot enabled while robot code restarts, so the new program starts enabled. Fether disables when the code-running bit clears, as the official DS does

## Safety model

Six layers, each independent of the others:

1. **The Systemcore's own Driver Station timeout.** `MrcCommDaemon` cuts the motor controllers 125 ms after the phone's last control packet, whatever robot code does. Measured: `fether-cli` killed mid-drive with no disabled packet, the drive motor's output was 0 V within 0.17-0.21 s and the wheel stopped within 0.3 s (three runs). This replaces the robot libraries' 250 ms input watchdog: robot code itself keeps seeing the last joystick values and stays "enabled" for 5 s (see [Daemon behavior](#daemon-behavior)), so this layer acts at the motors, not in robot code
2. **App lifecycle.** When the app leaves the foreground (call, notification shade, Control Center, app switch), it sends one disabled packet with zeroed joystick, stops sending and closes both connections
3. **Neutral latch.** After every (re)connect, and whenever the input device changes (controller plugged in, touch/controller switch), the app sends zeros until the driver's input has been neutral once. A stick or trigger held through a reconnect cannot move the robot
4. **Enabled only while the robot answers.** Enabled goes out only while the robot's status replies are arriving (within 250 ms); after 500 ms without one the app counts the link as lost. Measured with a fake robot: Enabled stops going out within 0.35 s of the replies stopping
5. **Enable is explicit and short-lived.** Enable is forced off after every (re)connect, a lost link, the app leaving the foreground, a mode change, a frozen app, and when robot code stops or restarts (the daemon itself would keep the robot enabled into the next program). The encoder cannot express FMS attached, timed match, e-stop, or the restart-code and reboot requests; a test checks every combination. Disable is the only stop: there is no e-stop, because the Systemcore's e-stop latches until its daemon is restarted
6. **A frozen app disables.** Packets go out from their own queue, but touches, controllers and Disable all arrive on the app's main thread. That thread checks in every 50 ms; after 250 ms without a check-in the session disables, zeroes the joystick and keeps enabling off until the app has been responsive for 0.5 s, so taps made during the freeze don't enable the robot afterwards. Without this the robot would keep hearing Enabled and the last stick values, and its own timeout would never trip. Checked by freezing the app for 2 s in the Simulator against a fake robot; not yet tried on an iPhone or a real robot

## Using it in robot code

Nothing Fether-specific: the phone is an Xbox controller on Driver Station port 0, and Enable, mode and match state come through WPILib as usual. Use `XboxController(0)` or `CommandXboxController(0)` (or `Gamepad(0)`) in C++, Java or Python, with WPILib 2027's 0-based button numbers. For example, in RobotPy 2027 (verified on hardware):

```python
self.xbox = wpilib.XboxController(0)
self.pad = commands2.button.CommandXboxController(0)
self.pad.a().while_true(self.intake.run_intake())

def teleop_periodic(self):
    self.drive.arcade_drive(-self.xbox.get_left_y(), -self.xbox.get_right_x())
```

`print`/`System.out`/`std::cout` lines and `DriverStation.reportWarning`/`reportError` show in the app's Log tab, as they would in the official Driver Station. Triggers are analog when a game controller drives and 0 or 1 from the touch pad. See [Game controllers](#game-controllers-usb-and-bluetooth) for the full mapping.

Two things the Systemcore does that robot code should know about: if the phone stops sending, the motors are cut within about 0.2 s but WPILib keeps reporting enabled, with the last joystick values, for 5 s; and when robot code restarts, Fether disables, so the driver enables again on purpose.

## The iPhone app

### Build and run

Building needs a Mac with Xcode. To just use the app, get it from the [App Store](https://apps.apple.com/app/fether-robot-control/id6848372530).

```bash
brew install xcodegen
```

```bash
cd ios && xcodegen
```

Open `ios/Fether.xcodeproj`, select your team under Signing & Capabilities, change the bundle identifier (`com.boscostixs.Fether`) to one your team owns, e.g. `org.team1234.Fether`, and run on an iPhone. The first time, the iPhone asks you to trust the developer: Settings › General › VPN & Device Management.

### Connecting

Join the robot's Wi-Fi, then fill in **Team Info** at the top of Settings (pick FRC or FTC and enter your team number). The robot radio (FRC) or Control Hub (FTC) address fills in on its own. Other options:

| Preset | Address | Use |
| --- | --- | --- |
| Systemcore AP | `172.30.0.1` | Systemcore's built-in access point |
| Robot radio | `10.TE.AM.2`, e.g. `10.12.34.2` | From your team number; filled in automatically |
| Control Hub | `192.168.43.1` | Control Hub default |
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

| No link | Disabled |
| :---: | :---: |
| <img src="branding/readme/controller-offline.png" alt="Controller screen with a blue glow, offline"> | <img src="branding/readme/controller-disabled.png" alt="Controller screen with a red glow, disabled"> |
| **Enable requested** | **Enabled** |
| <img src="branding/readme/controller-pending.png" alt="Controller screen with an amber glow, enabling"> | <img src="branding/readme/controller-enabled.png" alt="Controller screen with a green glow, enabled"> |

**Panel (portrait).** Three tabs:

- **Drive:** ENABLE and DISABLE side by side (the one in effect is lit), Teleop / Auto, what the robot reports, link, battery and host, and the connected game controller with a live view of its input. Changing mode while enabled disables the robot; enable again.
- **Log:** the robot's console (prints, warnings, errors and WPILib alerts), plus the app's events. Minimum level, app events on or off, wrap, pause, clear and Share.
- **Settings:** host presets or a custom address, driver name, stick dead zone, control-press haptics, replay the gesture tutorial, and version info.

In portrait the touch pad isn't on screen, so touch input reads neutral; a game controller still drives. Losing the connection, a reconnect, locking the phone, switching apps, or a mode change all drop back to disabled.

### Game controllers (USB and Bluetooth)

Plug a controller into the iPhone's USB-C port (or Lightning through Apple's Lightning to USB 3 Camera Adapter), or pair it over Bluetooth. iOS recognizes these over either link: Xbox Wireless/Series, PlayStation DualSense and DualShock 4, Nintendo Switch Pro, and MFi controllers. A connected controller always drives: the on-screen pad becomes a live mirror of it, and touch comes back when it disconnects.

iOS gives apps no raw USB HID access, so a generic USB gamepad that iOS itself does not recognize (most DirectInput or "PC" pads) cannot be used by this or any iOS app. With several controllers connected, the one touched last drives.

Robot code sees the phone as one Xbox controller on port 0 (`XboxController(0)`, `CommandXboxController(0)`), named `Fether-<driver name>`, whatever is driving it. Button numbers are WPILib 2027's, which start at 0:

| WPILib 2027 | Xbox | PlayStation | Touch pad |
| --- | --- | --- | --- |
| Axis 0, 1 (left X, Y) | Left stick | Left stick | Left stick |
| Axis 2, 3 (right X, Y) | Right stick | Right stick | Right stick |
| Axis 4, 5 (left, right trigger, 0 to 1) | LT, RT (analog) | L2, R2 (analog) | L2, R2 (0 or 1) |
| Button 0 A | A | Cross | A |
| Button 1 B | B | Circle | B |
| Button 2 X | X | Square | X |
| Button 3 Y | Y | Triangle | Y |
| Button 4 View | View | Create/Share | - |
| Button 6 Menu | Menu | Options | - |
| Button 7, 8 (left, right stick) | Stick presses | L3, R3 | - |
| Button 9, 10 (left, right bumper) | LB, RB | L1, R1 | L1, R1 |
| Button 11-14 (D-pad up, down, left, right) | D-pad | D-pad | D-pad |

Button 5 (Xbox/Guide) is never pressed: iOS reserves the Home/Guide button. The D-pad is buttons, as the official Driver Station sends a gamepad's D-pad; there is no POV.

## Adoption counting

Fether sends the program (FRC or FTC) and team number from Team Info to `worker/`, a Cloudflare Worker that stores one `(program, team, first_seen, installs)` row per team in D1. `installs` goes up by one with each report, and a phone reports a team once, so it is about how many installs the team has (reinstalling counts again). That is the whole payload: no device ID, robot address, logs or IP address is stored, and Worker logging is off. The app sends it once Team Info has sat unchanged for 10 seconds, or at launch if the server doesn't have it yet, and remembers a successful send. On the robot's offline Wi-Fi the request just fails and is retried at the next launch. Settings › About carries the disclosure. Count teams with `SELECT program, count(*) FROM teams WHERE installs > 0 GROUP BY program` in the `fether-teams` D1 database. The website reads the same table; set a team's `installs` to 0 to hide it there until it reports again.

The counter is unauthenticated, so anyone can POST junk team numbers; treat the count as approximate.

## Testing without an iPhone

`fether-cli` runs the same Driver Station session as the app. Close the official Driver Station first.

```bash
cd ios/Packages/FetherCore && swift build && swift test
```

```bash
.build/debug/fether-cli --host 172.30.0.1 --seconds 10 --pattern drive --enable
```

`--enable` enables the robot 0.3 s after connecting and `--mode auto` selects autonomous. Connection, robot state (with no robot code, e-stop and battery) and robot console lines are printed as they arrive. Patterns: `sweep`, `drive` (sticks only), `hold` (full forward; the neutral latch keeps it at zero), `zero`, and `inputs`, which steps through every axis, trigger, button and D-pad direction alone and prints each step, to compare with what robot code reads. `--drop-after S` kills the process mid-drive with no disabled packet, to exercise the robot's timeout. `--ds` and `--name` are accepted and ignored.

## Verification status

| Component | How it was verified |
| --- | --- |
| Driver Station protocol | Decoded from captures of the official Driver Station 2027.0.0-alpha-8 and confirmed against a probe robot program, the daemon's decode log and crafted packets (see [Driver Station protocol](#driver-station-protocol)). 10 unit tests against the captured fixtures: control packets rebuilt byte for byte, status and console frames parsed, and no input can set the request or e-stop bits |
| `DriverStationSession` | 7 tests against a fake robot on localhost: 50 Hz, RTT, enable gating when replies stop, reconnect stays disabled, robot code stopping disables, a frozen app disables and a queued Enable is ignored, suspend sends a disabled zero packet and stops, the neutral latch, console lines delivered once |
| Systemcore hardware (Pi 5 community image, Limelight OS 2027.0.0-beta15, RobotPy 2027.0.0a7, swerve on Phoenix 6 26.70), wheels up, no official Driver Station | A stock robot program with no Fether code (`CommandXboxController(0)`, arcade drive on the four drive Krakens), driven by `fether-cli`: every axis, both triggers, every button and all 8 D-pad directions read correctly through `XboxController`; teleop drove the motors (±2.5 V, ±3.3 rot/s at a 0.2 duty cap); **autonomous ran** (`autonomousPeriodic` at 50 Hz, motor driven); prints and warnings arrived in the console stream; a robot-code restart showed "no robot code", left the robot disabled, and the console followed the new program; killed mid-drive, motor output 0 V within 0.21 s. `fether-cli` reruns within 5 s are accepted (fixed UDP port) |
| The same robot on Systemcore 2027.1 (Limelight OS 2027.1.0-beta, build 271, WPILib 2027.1 beta), wheels up, 2026-12-22 | Every input read correctly; teleop drove the motors; killed mid-drive, the wheels stopped within about 0.3 s. Driven from the iPhone app over the robot's Wi-Fi: enabling, driving, disabling, leaving the app while enabled, and a robot-code restart. The official Driver Station 2027.1.0-beta was run and captured on the same robot, for comparison. Details are in the [test notes from that day](https://github.com/zadelobo/Fether/blob/f087c0ccbbe914a51921f575017e20ee7ebac02e/TO_TEST.md) |
| iOS app (`ios/Fether/`) | Builds for the Simulator with no new warnings. In the iOS Simulator against the robot: connected ("Live · 1 ms"), robot state and battery shown; sent to the background and back within 2 s, it stopped sending (the daemon's watchdog fired), then reconnected without being blocked. On a physical iPhone against the robot, checked by hand: enabling and driving, the three-finger enable and disable gestures, robot log lines in the Log tab, a controller plugged in mid-drive (output stays at zero until its sticks are centred), and driving on the floor |
| Battery reading | Checked by hand against a meter |
| Not verified at all | An official (non-Pi) Systemcore ([#41](https://github.com/zadelobo/Fether/issues/41)) |

## Known issues

- The protocol comes from an alpha Driver Station and a beta Systemcore image; a later release may change it. If the robot stops responding after an update, capture the official Driver Station again and compare with [Driver Station protocol](#driver-station-protocol) (the fixtures and tests make a diff easy). [`tools/protocol-watch`](tools/protocol-watch/README.md) checks each new Driver Station, Systemcore image and mrclib release without a robot, by driving mrclib's simulated daemon with `fether-cli`. As of 2026-12-18 the Systemcore 2027.1 daemon still decodes every Fether input, enable, mode, descriptor and console message as before, but logged Fether's old TCP hello (`0xfe`) as `Unknown Tag 254`. The official Driver Station 2027.1.0-beta, captured on a 2027.1 robot on 2026-12-22, never sends it: it opens with the joystick descriptors (`0x12`), then `0x1b`. So Fether no longer sends the hello, for any robot (owner decision, issue #30): teams should be on Systemcore 2027.1. On a 2027.0 image this loses WPILib alerts and robot version info (prints and errors still arrive). On 2027.1 both arrive without it: the robot sent them in that capture
- Inferred fields: control bytes 2, 4 (`0x40`) and 15, status byte 4 bits other than `0x20`, the `0x1b` liveness message, and the warning/error flag. They are sent as the official Driver Station sends them

## Contributing

Bug reports, fixes and robot test results are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first: Fether moves real robots, so some behavior must not change. Report security and safety problems privately, as [SECURITY.md](SECURITY.md) describes.

## License

Fether is licensed under the [Apache License 2.0](LICENSE). The Fether name and the feather logo are not covered by the license: if you publish a modified version, give it a different name and icon. See [NOTICE](NOTICE).

Fether is not affiliated with or endorsed by FIRST. Apple, iPhone and App Store are trademarks of Apple Inc.
