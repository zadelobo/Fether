# To test

Things that are unconfirmed or untested, how to check each, and where the code is. Tick an item only after a person has seen it work; update the README's "Verification status" and "Known issues" when one is settled.

Test setup used so far: a Pi 5 Systemcore, Limelight OS 2027.0.0-beta15, RobotPy 2027.0.0a7, reached over Ethernet (`ssh robot`, `robot.local`, link-local 169.254.108.93 on the USB Ethernet adapter). Wheels off the ground for anything that enables.

## Results on Systemcore 2027.1 (2026-12-22)

Setup: the same Pi 5, now on `limelightosr-2027.1.0-beta-release` (271) with the Pi 5 patches, RobotPy 2027.1.0b1 (2026dev branch `robotpy-2027.1`, commit `a75507e`), Phoenix 6 26.70.0a2, wheels up. Run by Claude with `fether-cli`, not the iPhone app, so nothing below is ticked. Logs were read from `mrccomm`, the robot program and NetworkTables.

- **Connect, enable, drive, disable:** work. Measured speed followed the `drive` pattern up to 0.97 m/s, turning up to 0.23 rad/s, and went to 0 on disable. All 12 CAN devices found, no CAN bus errors.
- **Inputs:** all 28 steps of `--pattern inputs` (sticks, triggers, 10 buttons, 8 D-pad directions) read correctly through `XboxController(0)`, using a print-only robot program.
- **Fether killed mid-drive:** daemon watchdog after 125 ms, wheels at 0 within about 0.3 s. Robot code saw `is_enabled()` go false about 0.14 s after the watchdog. On 2027.0 that took 5 s, so the README's "5 s window" looks fixed in 2027.1.
- **`0xfe` hello:** the daemon logs `Unknown Tag 254` once per connection and carries on. A TCP-only probe got identical messages with and without `0xfe`, alerts (`0x17`-`0x19`) and version info (`0x1c`) included. So 2027.1 does not need it; 2027.0 still does.
- **Official Driver Station 2027.1.0-beta, captured on the robot (disabled):** it never sends `0xfe`. On TCP 1740 it opens with `0x12` (joystick descriptors, count 0 with no controller), then `0x1b 02` about 10 ms later and again after 8 s. The robot answered with alerts and version info as usual. Control packets on UDP 1110 still use version byte `0x02` and byte 4 = `0x40`. The Driver Station connects while its startup "press the spacebar" screen is still showing. Capture kept locally: `~/Downloads/fether-2027.1/ds-2027.1.0-connect.pcap`.
- **Version info (`0x1c`):** arrives on connect. The `ds-version-handling` session reported "Robot Controller limelightosr-2027.1.0-beta-release" and "WPILib 2027.1.0b1 (Python)".
- **`0x1c` device number:** big endian is confirmed by nonzero values (`00 00 00 0a` with "CANcoder"). The values seen (2-8, 10-13) run one above the matching CAN IDs, so it is not simply the CAN ID.
- **Tags not in the README:** `0x1d` = `07eb 0001` (looks like 2027 and 1, so perhaps the protocol or image version), `0x1e` (usage reporting, e.g. "Framework" / "TimedRobot"), `0x16` (8-byte alert ids, seen when robot code restarted; perhaps alert removed). Meanings inferred.
- **Official Driver Station 2027.1.0-beta, enabled (wheels up, no controller, run by Claude):** Teleop 3.5 s, Autonomous 4.3 s and Utility 19 s each enabled and disabled cleanly. Autonomous drove about 1.0 m/s; the Utility spin test passed all 8 motors. In the control packets, byte 3 was `0x06` / `0x05` / `0x07` when enabled in Teleop / Autonomous / Utility (`0x04` = enabled, low bits = mode), byte 4 stayed `0x40`, and byte 15 repeated the mode (2 / 1 / 3), except for a brief 0 right after the Driver Station started. After Autonomous was disabled, the Driver Station went back to Teleop by itself.
- **Battery:** the official Driver Station showed 0.00 V throughout, while tag `0x35` carried about 12.1 V and the motor controllers measured about 12.65 V. So `0x35` tracks the battery roughly on this Pi, but the official Driver Station does not display it. Not explained.
- **iPhone app:** the user drove the robot with it on 2027.1 and reported that it works. The phone had the `ds-version-handling` build installed that day. Not reported either way: wheels up or on the floor, the version rows, the Log tab, the three-finger gestures, and disabling when robot code stops. The robot's log agrees: one connection over the robot's Wi-Fi (12:37:15 to 12:39:03), enabled in Teleop for 57 s without a dropout, the A button read twice, then a clean disable. `Unknown Tag 254` was logged once and changed nothing.
- **CAN HAT:** the `mcp251xfd` driver logged a few "CRC read error ... retrying" lines on both channels in about 100 minutes. No CAN bus errors or dropped frames. Watch whether they get more frequent.
- **Not tested:** a controller on the official Driver Station, autonomous from Fether, driving on the floor.

**Do not use the web OTA with a stock `.llupdate` on this Pi**, as the flashing item below suggests: it replaces a whole system slot and would drop the Pi 5 and CAN patches. Build the image with `systemcore-rpi5-port` and write the card instead.

## 1. Wrong-protocol handling and robot version display (2026-12-21)

**Branch:** `ds-version-handling` (pushed to origin, commit `1000d82`; not merged into `main`, so `main` has none of this code). Check it out with `git switch ds-version-handling` before testing. Files: `DSProtocol.swift`, `DSConsole.swift`, `DriverStationSession.swift`, `Support.swift`, the app's `AppModel`/`ControllerScreen`/`PanelScreen`/`SettingsView`/`ContentView`, three test files, `README.md`.

Verified so far: `swift test` (33 pass); simulator against a fake robot (Wrong Protocol screen with the message and ENABLE unavailable, connected state, About rows); the real 2027.0 robot, disabled, no motion (connected at about 2 ms, accepted replies, 8.8 V); protocol-watch in a Linux container (only the expected `Unknown Tag 254`).

- [ ] **Install on the iPhone and use it normally.** Run `.claude/skills/install-on-phone/install.sh` with the phone plugged in and unlocked (it failed on 2026-12-21: no paired iPhone). Check Drive, Log and Settings look right, including the new Troubleshooting entry "Wrong Protocol".
- [ ] **Normal drive still works on the real robot.** On the phone, join the robot network, Enable in Teleop with wheels up, drive, Disable. Expect the same as before the change: motors respond, robot code stopping disables, the three-finger gestures work.
- [ ] **Wrong Protocol on a real robot of another generation.** Needs a Systemcore on a different Year.Major (or any device that answers UDP 1110 with a version byte other than `0x02`). Expect "Wrong Protocol" (amber) within about 1 s, the message "Robot speaks a different protocol. Update Fether or the robot image.", ENABLE unavailable, a Log line, and "Connecting" only for a robot that is truly silent. No such robot has been available; only a fake one was used. Cheaper stand-in: run a small UDP echo on the robot's address that flips byte 2 of each control packet (see the fake robot in `DriverStationSessionTests.swift`).
- [ ] **Mismatch clears.** With the above running, stop the fake or fix the robot: the screen should return to Connecting (replies stop) or Connected, and stay disabled until Enable is pressed again.
- [ ] **Unsupported-reply threshold.** The rule (at least 10 unsupported replies over 1 s with none accepted) is my choice, not measured. Check on a real network that it neither flickers on stray traffic nor takes too long.
- [ ] **Robot version rows on a real robot.** Settings › About should list the robot's published versions while connected. On the 2027.0 test robot no `0x1c` arrived in 20 s after the hello, so the row read `--`. Find what makes the robot send it (a robot-code restart? the official Driver Station's other messages?), then recheck. Probe: connect to TCP 1740, send the `0xfe` hello and a descriptor, and print tag `0x1c` frames.
- [ ] **`0x1c` device-id byte order.** Zero in the only capture, so unproven. Capture a `0x1c` with a nonzero device id (a CAN device version) and confirm big endian. Until then only bus 31, device 0 is shown.

## 2. Systemcore 2027.1 (nothing here has run on a real robot)

**Branch:** `main` (shipped code; no branch needed).

Needs a Systemcore on a 2027.1 image (`limelightosr-2027.1.0-beta-release-271`), WPILib 2027.1.x robot code and the official Driver Station 2027.1.0-beta.

- [ ] **Does Fether work at all on 2027.1?** Connect, Enable, drive with wheels up, every axis, trigger, button and D-pad direction (`fether-cli --pattern inputs`), prints and warnings in the Log tab. protocol-watch shows the simulated daemon (mrclib 2027.1.3) decodes all of this like the 2027.0 baseline; a real robot is the confirmation.
- [ ] **The `0xfe` TCP hello (`Unknown Tag 254`).** With the official 2027.1 Driver Station: (1) capture the TCP 1740 stream (`tcpdump -w` or Wireshark on the Mac; the Pi image has no tcpdump) and check whether the official DS sends `0xfe` first, and what it sends instead or as well; (2) connect Fether and the official DS in turn to the same robot code and compare what the robot sends back: alerts (`0x17`-`0x19`) and version info (`0x1c`) arriving or not, with and without Fether's `0xfe`; (3) check `sudo journalctl -u mrccomm` for `Unknown Tag 254` and for dropped or rejected control or joystick packets; (4) compare Settings' version rows with the image version. Only then change the hello. Do not remove `0xfe` without this evidence: the 2027.0 image needs it for alerts and version info.
- [ ] **Flash the Pi to the 2027.1 image, then redo the Fether run (issue #13).** Files are in `~/Downloads/fether-2027.1/image/` (`limelightsystemcorebeta-limelightosr-2027.1.0-beta-release.llupdate`, 764 MB, from release `limelightosr-2027.1.0-beta-release-271`). Flash with Hardware Manager 2.0.7 or the web OTA in the UI at `http://robot.local/`. Afterwards: (1) `/etc/can_bus_mode` is probably gone, so restore `can_s0=classic 1000000` and disable `limelight_canbuswatchdog` (see the test-robot setup above); (2) redeploy robot code, since our RobotPy is 2026dev and the 2027.1 daemon API went from 13 to 17; (3) run `fether-cli --host <ip> --seconds 5 --pattern zero` (disabled, no `--enable`) and read `sudo journalctl -u mrccomm --since "-40s"` for `Unknown Tag 254`. Already seen on 2027.0.0-beta15 (2026-12-21): no `Unknown Tag` line, descriptors and control data accepted, `[robot INFO]` prints arrive. Do not disassemble the robot's binaries; the Limelight EULA forbids it.
- [ ] **Capture the official Driver Station 2027.1.0-beta against the 2027.1 image.** The beta DS is downloaded at `~/Downloads/fether-2027.1/ds/FirstDriverStation-macOS-2027.1.0-beta.pkg` (not installed; `/Applications/FirstDriverStation.app` is the older build). Needs `sudo`, so run it yourself, before the DS connects: `sudo tcpdump -i en10 -w ~/Downloads/fether-2027.1/ds.pcap tcp port 1740`. It only listens on the Ethernet adapter and changes no network settings. Then read the first bytes the DS sends after the connect and compare with the README row for `0xfe`.
- [ ] **Post the 2027.0 result on issue #13.** Not posted yet (the comment was held for approval). Content: on 2027.0.0-beta15 `mrccomm` logs no `Unknown Tag`, alerts and prints still arrive, so Fether keeps `0xfe` for 2027.0; 2027.1 behaviour still open.
- [ ] **Re-record `tools/protocol-watch/expected_trace.json`** and advance `baseline.json` only after the two items above pass on hardware.
- [ ] **Run protocol-watch with Docker on a normal setup.** On this Mac `check.py` only ran inside a Linux x86-64 container (colima + Rosetta; `docker run --platform linux/amd64` with the Docker socket mounted and a work dir shared by path). One of three runs showed a `break` (joystick decode off by a few steps) that did not repeat; confirm it is emulation timing by running it on a native Linux x86-64 host.

## 3. Older items from the README that were never verified

**Branch:** `main` (shipped code).

- [ ] **Backgrounding while enabled.** Enable, then leave the app (home, call, Control Center). Expect one disabled packet, then silence, and the robot disabled. Measure how fast the motors stop.
- [ ] **A controller plugged in mid-drive.** The neutral latch should hold output at zero until the sticks are neutral once.
- [ ] **Haptics** on enable, disable and button presses.
- [ ] **Driving on the floor,** not just wheels up.
- [ ] **An official (non-Pi) Systemcore.** Everything so far is the community Pi 5 image.
- [ ] **A real battery reading checked against a meter.** The battery tag `0x35` (millivolts, first 16 bits) is inferred; this Pi image has no battery sense in WPILib (it read 7.9-10.6 V and 8.8 V on 2026-12-21).
- [ ] **Driver Station versions other than 2027.0.0-alpha-8.**
- [ ] **Inferred protocol fields:** control byte 2 (`0x02` version), byte 4 (`0x40`), byte 15; status byte 4 bits other than `0x20`; the `0x1b` liveness message; the warning/error flag (RobotPy 2027.0.0a7 sends `reportError` as a warning); alert tags `0x18`/`0x19`; console tags `0x1a`, `0x13`, `0x15`; and how POVs are encoded (Fether sends the D-pad as buttons). Check each against the official Driver Station's capture and the daemon's `journalctl -u mrccomm` decode log.
- [ ] **The 5 s window after a Driver Station drops.** WPILib's `isEnabled()` stays true for 5 s and joystick values are never zeroed, so robot code that does something other than drive CAN motors sees a 5 s window. Only the motor cut-off (about 0.2 s) has been measured.
