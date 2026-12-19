# Protocol watch

Checks whether a new FIRST Driver Station, Systemcore image or mrclib release changes the Driver Station protocol in a way that affects Fether, without a robot.

The Systemcore's Driver Station server lives in `MrcCommDaemon`, and the same server ships in **mrclib**, the library WPILib links to talk to the daemon. On Linux x86-64, mrclib's simulated system server (`MRC_SimSystemServer_Initialize`, the one WPILib's `halsim_ds_socket` uses) runs that daemon in-process: it listens on UDP 1110 and TCP 1740 and logs the same messages as the robot ("Control Data Changed", "Blocking colliding packet", "Watchdog timeout in daemon"). `probe_robot.cpp` is a stand-in robot program that starts it and prints, as JSON, everything it decodes. `check.py` drives it with `fether-cli` and compares the result with `expected_trace.json`, recorded against the mrclib from the period Fether was verified on hardware.

## What it checks

1. **Versions**, from git tags (no GitHub API needed): Driver Station (`wpilibsuite/FirstDriverStation-Public`), Systemcore image for official/beta and alpha hardware (`LimelightVision/systemcore-os-public`), and the newest mrclib release on FRC Maven. Each is compared with the last verified version (`baseline.json`, or `--state`).
2. **Systemcore changelog** since the verified image, for lines that touch the DS link.
3. **Conformance**, when anything is new (or with `--force`): three scenarios against the newest mrclib.
   - Teleop: every axis, both triggers, all buttons and 8 D-pad directions (`--pattern inputs`), enable, joystick descriptor, status replies, robot prints and warnings back to Fether
   - Autonomous enable
   - Drop: Fether stops mid-drive without a disabled packet; the daemon's watchdog cut-off is read from its own log
4. **Diff** with the verified version: decoded joystick trace step by step, descriptor, daemon messages, mrclib API version and headers, op-mode fields, watchdog timing.

## Verdict

| Status | Meaning |
| --- | --- |
| green | Nothing new, or new releases decode Fether exactly as the verified version did. The new versions become the verified ones |
| orange | Something new that may matter: a DS-related changelog line, a new daemon message, a changed decode header or op-mode field, a slower watchdog, an image/DS version mismatch, or a check that could not run. Verified versions stay until someone reviews |
| yellow (widget only) | The daily run fixed the problem in an open draft PR: on that PR's branch the check finds no red or orange, and the fix needs no test on a physical robot. Merge it to go green |
| red | The new daemon decodes Fether differently or not at all: rejected packets, no enable, a joystick step that differs, missing console, no watchdog cut-off |

Orange and red persist across runs until the verified versions are moved forward (pass the new state with `--state`, or update `baseline.json`).

## Daily run and fixes

The workflow `.github/workflows/protocol-watch.yml` runs every morning on GitHub Actions (or by hand from the Actions tab; tick **test** to open and close a test PR and issue). It checks `main` with `check.py --daily`; when the result is orange or red, Claude Code always attempts a fix (see [FIXING.md](FIXING.md)) and opens a draft PR when it passes (needs an `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN` repository secret), otherwise the workflow opens or updates one `protocol-watch` issue. An open fix PR whose branch clears every red and orange finding, and that needs no robot test (no `needs-robot-test` label, no change under `ios/`), makes the status yellow. The final status is pushed to the branch `protocol-watch-status`, which the iPhone widget's daily task reads.


The scheduled task runs `check.py --daily --state <widget data.json>` on a checkout of `main`, so the status follows the Fether code in the repository as well as upstream releases. When the result is orange or red it may open one draft PR for the kinds of problem listed in [FIXING.md](FIXING.md), and reports everything else on the widget.

## Limits

- The Driver Station itself is closed source and its release assets are not reachable from cloud sessions, so a new DS release is tracked by tag only. What Fether depends on is the robot side, which this does test
- mrclib on FRC Maven is the closest public proxy for the daemon in a Systemcore image. A matching version is the best available evidence, not proof: confirm on a robot before relying on a red-to-green change
- The baseline pairing (mrclib `2027.1.0-alpha-1-119-gc10fca9` with Systemcore beta15) is inferred from publish dates; its 125 ms watchdog and joystick mapping match what was measured on hardware

## Running it

Needs Swift 6 (for `fether-cli`), g++, Docker (mrclib needs glibc 2.41, so the probe runs in `debian:trixie`), and network access to github.com, frcmaven.wpi.edu and storage.googleapis.com.

```bash
python3 tools/protocol-watch/check.py --out status.json            # versions; conformance only if something is new
python3 tools/protocol-watch/check.py --force --out status.json    # always run conformance
python3 tools/protocol-watch/check.py --state last.json --out status.json
```

`SWIFT_BIN` points at a `swift` binary if it is not on `PATH` or in `/opt/swift`; `PROTOCOL_WATCH_WORK` sets the scratch directory (default `/tmp/protocol-watch`). The output is `status.json`: `status`, `headline`, `latest`, `verified` (advanced when green), `new`, `findings` (`info`, `orange`, `red`) and the conformance summary.

The Fether protocol widget (an iPhone Home Screen widget in the Claude app, source in `widget/`) reads its own `data.json`; pass that file as `--state` and the checker takes its verified versions and history from it.

To re-record the expectation after a confirmed hardware test on a new version:

```bash
python3 tools/protocol-watch/check.py --record-trace --mrclib <version> --out /dev/null
```
