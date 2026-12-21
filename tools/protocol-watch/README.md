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

`check.py` decides whether Fether needs a fix: **green** when it finds nothing at level `break`, `change` or `error`, **red** when it does. The workflow then sets the final color from the fix PR:

| Color | Meaning |
| --- | --- |
| green | Up to date: Fether works with the current versions. New versions become the verified ones |
| blue | The check finds nothing to fix, but a merged fix is not in the App Store build yet: it is waiting for App Review or release (`.github/workflows/release.yml`). Goes green once the App Store serves it |
| yellow | A minor change, confirmed by the check: a fix PR is open, the check on its branch finds nothing left to fix, and it needs no physical robot test. Merge it to go green |
| orange | A major change: a fix PR is open and the check on its branch finds nothing left to fix, but it needs a physical robot test before you approve it (labelled `needs-robot-test`, or it changes anything under `ios/`) |
| red | A fix is needed and no PR clears it, for any reason. An issue is opened |

Finding levels, the colors and what the fix step may do are in [FIXING.md](FIXING.md). Changelog lines that mention the Driver Station, the version mismatch between the image and the newest public Driver Station, and header or API version changes are `info`: listed for context, never a reason for a fix. A non-green result keeps the verified versions until a run is green, or until they are moved forward with `--accept`.

## Daily run and fixes

The workflow `.github/workflows/protocol-watch.yml` runs every morning on GitHub Actions (or by hand from the Actions tab; tick **test** to open and close a test PR and issue). It checks `main` with `check.py --daily`. When a fix is needed, Claude Code always attempts one (needs the Claude GitHub App and an `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN` repository secret) and opens a draft PR when the check passes on its branch; otherwise the workflow opens one `protocol-watch` issue per finding (with version labels and a season milestone), comments on it when a new release still shows the finding, and closes it when the finding is gone. The final status is published to https://fether.zadelobo.com/protocol-status.json (served by the site's Cloudflare Worker in `zadelobo/fether-site`, which accepts it only with this workflow's GitHub OIDC token from `main`), and the iPhone widget's daily task reads it there. Merging a fix PR that changes the app ships it to the App Store, and its issues close once that version is live: see [Release](../release/README.md).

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

`SWIFT_BIN` points at a `swift` binary if it is not on `PATH` or in `/opt/swift`; `PROTOCOL_WATCH_WORK` sets the scratch directory (default `/tmp/protocol-watch`). The output is `status.json`: `status`, `headline`, `latest`, `verified` (advanced when green), `new`, `findings` (`info`, `orange`, `red`) and the conformance summary. `verified` includes the WPILib release that matches the verified image by release date; WPILib is never tested and never counts as new. The workflow's `github_report.py report` adds `github` (issues, fix PR) and `app_store`: the version Apple's public lookup serves, the newest `vX.Y.Z` GitHub release and whether it is `github` only, `submitted` or `live`, and the `awaiting-release` issues, all read from what `.github/workflows/release.yml` leaves behind, so the App Store Connect key stays in that workflow. `pending` is true while a merged fix is not yet in the App Store build. The site's status page (https://fether.zadelobo.com/status) reads all of it.

The Fether protocol widget (an iPhone Home Screen widget in the Claude app, source in `widget/`) reads its own `data.json`; pass that file as `--state` and the checker takes its verified versions and history from it.

To re-record the expectation after a confirmed hardware test on a new version:

```bash
python3 tools/protocol-watch/check.py --record-trace --mrclib <version> --out /dev/null
```
