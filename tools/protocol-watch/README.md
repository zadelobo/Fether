# Protocol watch

Checks whether a new FIRST Driver Station, Systemcore image or mrclib release changes the Driver Station protocol in a way that affects Fether, without a robot.

The Systemcore's Driver Station server lives in `MrcCommDaemon`, and the same server ships in **mrclib**, the library WPILib links to talk to the daemon. On Linux x86-64, mrclib's simulated system server (`MRC_SimSystemServer_Initialize`, the one WPILib's `halsim_ds_socket` uses) runs that daemon in-process: it listens on UDP 1110 and TCP 1740 and logs the same messages as the robot ("Control Data Changed", "Blocking colliding packet", "Watchdog timeout in daemon"). `probe_robot.cpp` is a stand-in robot program that starts it and prints, as JSON, everything it decodes. `check.py` drives it with `fether-cli` and compares the result with `expected_trace.json`, recorded against the mrclib from the period Fether was verified on hardware.

## What it checks

1. **Versions**, from git tags (no GitHub API needed): Driver Station (`wpilibsuite/FirstDriverStation-Public`), Systemcore image for official/beta and alpha hardware (`LimelightVision/systemcore-os-public`), and the newest mrclib release on FRC Maven. Each is compared with the newest version that a green run passed with (`simulated` in `--state`, or in `baseline.json`).
2. **Systemcore changelog** since that image, for lines that touch the DS link.
3. **Conformance**, when anything is new (or with `--force` or `--daily`): three scenarios against the newest mrclib and against each version in `supported_mrclib` in `baseline.json`, so that a fix for a new release cannot break teams on an older image. Downloads are cached. A version that cannot be downloaded is an `error` finding that names it, and the others still run. The job summary lists each version with its result and time.
   - Teleop: every axis, both triggers, all buttons and 8 D-pad directions (`--pattern inputs`), enable, joystick descriptor, status replies, robot prints and warnings back to Fether
   - Autonomous enable
   - Drop: Fether stops mid-drive without a disabled packet; the daemon's watchdog cut-off is read from its own log
4. **Diff** with `expected_trace.json`, minus what `expected_diffs.json` lists for that version: decoded joystick trace step by step, descriptor, daemon messages, mrclib API version and headers, op-mode fields, watchdog timing.

## Verdict

`check.py` decides whether Fether needs a fix: **green** when it finds nothing at level `break`, `change` or `error`, **red** when it finds a `break` or a `change`, **unknown** when it finds only errors, which means that the check could not run. The workflow then sets the final color: red, orange, yellow, unknown, attention, blue or green. What each means, the finding levels and what the fix step may do are in [FIXING.md](FIXING.md).

Changelog lines that mention the Driver Station, the version mismatch between the image and the newest public Driver Station, and header or API version changes are `info`: listed for context, never a reason for a fix.

### Two sets of versions

| In the status | Meaning | Who changes it |
| --- | --- | --- |
| `simulated` | The newest versions a run passed with, against mrclib's simulated daemon | A green run, by itself (or `--accept`) |
| `robot_tested` | The versions Fether was driven with on a physical robot | Only a reviewed commit to `robot_tested` in `baseline.json`, after a hardware test. The app shows them in Settings > About, so change `TestedVersions.swift` in the same commit (a FetherCore test compares them) |

"Confirmed on a robot" is said only of the second. Older status files had one set, `verified`, moved on by green runs: it is read as `simulated`.

## Daily run and fixes

`.github/workflows/protocol-watch.yml` runs every day at 5:07 in Chicago, winter and summer, 45 minutes before the widget's own run (GitHub can start a scheduled run late, sometimes by hours; the widget then shows the day before). The release workflow starts it too, whenever a fix's way to the App Store changes the status (see [Release](../release/README.md)). You can also run it from the Actions tab; tick **test** to open and close a test PR and issue instead of reporting. Each job has only the permissions it needs, on its own machine:

| Job | What it does | Can write |
| --- | --- | --- |
| `check` | `check.py --daily` on `main` | nothing |
| `decide` | Finds the open fix PR and your `/fix` comments, and decides whether to attempt a fix | nothing |
| `fix` | Claude Code writes a patch and `attempt.md`, in at most 25 minutes. Its token only reads, and it has no OIDC token | nothing |
| `validate` | Refuses a patch outside the allowed paths, then grades it with `main`'s own checker | nothing |
| `open-pr` | Commits the graded tree, pushes the branch and opens the draft PR. Runs no code from the patch | branches and PRs |
| `grade-pr` | Grades a fix PR that was already open, with `main`'s own checker | nothing |
| `report` | Sets the color, keeps the issues, writes `final.json`. Runs whatever failed above | issues, PR comments |
| `publish` | Sends `final.json` to the site. The only job with an OIDC token, and only on `main` | the site's status |

If the `check` job itself dies, or the report cannot be finished because GitHub does not answer, the workflow still publishes `unknown`, with the history of the last status.

To answer an attempt that needs a decision, comment `/fix` and what you decided on its issue: see "Answer on the issue" in [FIXING.md](FIXING.md). `.github/workflows/fix-command.yml` starts the run.

The final status is published to https://fether.zadelobo.com/protocol-status.json, served by the site's Cloudflare Worker in `zadelobo/fether-site`, which accepts it only with this workflow's GitHub OIDC token from `main`. The status page (https://fether.zadelobo.com/status) and the iPhone widget's daily task read it there. Merging a fix PR that changes the app ships it to the App Store, and its issues close once that version is live: see [Release](../release/README.md).

### Setup

| Name | Kind | For |
| --- | --- | --- |
| `CLAUDE_CODE_OAUTH_TOKEN` or `ANTHROPIC_API_KEY` | secret | The fix attempt |
| `FETHER_BOT_CLIENT_ID` | variable | The GitHub App that opens fix PRs |
| `FETHER_BOT_LOGIN` | variable | Its login, `<app name>[bot]`. It joins the allowlist in `trust.py` |
| `FETHER_BOT_PRIVATE_KEY` | secret | Its private key |

The GitHub App is optional. PRs opened with the default workflow token start no other workflow, so without the App each fix PR says that CI and the Claude review must be started by hand (close and reopen it, or mark it ready for review). The App needs repository permissions Contents and Pull requests, both read and write, and to be installed on this repository only.

## Files

| File | |
| --- | --- |
| `check.py` | The check: versions, FetherCore tests, conformance |
| `findings.py` | Finding levels and keys. Issues on GitHub carry these keys, so a key must never change |
| `github_report.py` | Issues, fix PRs and the final color |
| `trust.py` | Whose PRs, comments and labels count, markers, and the release's recorded progress |
| `patch_filter.py` | Which drafted patches may be applied |
| `baseline.json` | `robot_tested`, the starting `simulated` set, `supported_mrclib` |
| `expected_trace.json`, `expected_diffs.json` | What the daemon must decode, and per version what may differ |
| `probe_robot.cpp` | The stand-in robot program |
| `widget/` | The iPhone widget |

The tests are in `tools/tests` and need no network or token:

```bash
pip install -r tools/tests/requirements.txt
pytest tools/tests && node --test tools/tests/widget.test.mjs
tools/ci/lint.sh   # actionlint and shellcheck
```

## Limits

- The Driver Station itself is closed source and its release assets are not reachable from cloud sessions, so a new DS release is tracked by tag only. What Fether depends on is the robot side, which this does test
- mrclib on FRC Maven is the closest public proxy for the daemon in a Systemcore image. A matching version is the best available evidence, not proof: confirm on a robot before relying on a red-to-green change
- A green or yellow result comes from simulation. Only `robot_tested` says what a robot confirmed
- The fixing agent's code runs in `fix` and `validate`, on machines with no write token. The key for Claude is on the machine that runs `fix`, so limit what it can spend
- Which mrclib a Systemcore image carries is inferred from publish dates: `2027.1.3` for 2027.1.0-beta (build 271), and `2027.1.0-alpha-1-119-gc10fca9` for beta15. The older one's 125 ms watchdog and joystick mapping match what was measured on hardware

## Running it

Needs Swift 6 (for `fether-cli`), g++, Docker (mrclib is x86-64 only and needs glibc 2.41, so the probe runs in `debian:trixie`, pinned to a digest in `check.py`), and network access to github.com, frcmaven.wpi.edu and storage.googleapis.com.

```bash
python3 tools/protocol-watch/check.py --out status.json            # versions; conformance only if something is new
python3 tools/protocol-watch/check.py --force --out status.json    # always run conformance
python3 tools/protocol-watch/check.py --state last.json --out status.json
```

`SWIFT_BIN` points at a `swift` binary if it is not on `PATH` or in `/opt/swift`; `PROTOCOL_WATCH_WORK` sets the scratch directory (default `/tmp/protocol-watch`). The output is `status.json`: `status`, `headline`, `latest`, `simulated`, `robot_tested`, `new`, `findings` (each with its level, and the mrclib version it was seen on), `conformance` (the newest version), `conformance_versions` (every version tested, with its result and seconds) and `history` (each run with its color and the keys of its error findings). `simulated` includes the WPILib release that matches the image by release date; WPILib is never tested and never counts as new.

`github_report.py report` adds `github` (issues, and the fix PR with `needs_robot_test` and `needs_checker_review`) and `app_store`: the version Apple's public lookup serves, the newest `vX.Y.Z` GitHub release and whether it is `github` only, `submitted` or `live`, the `awaiting-release` issues, `shipping` (a merged fix whose release is under way), `problem` (`{kind, version, detail}`, where kind is `rejected` or `release_failed`), and `pending`, true while a merged fix is not yet in the App Store build. All of it is read from what `.github/workflows/release.yml` leaves behind on GitHub, so the App Store Connect key stays in that workflow.

The Fether protocol widget (an iPhone Home Screen widget in the Claude app, source in `widget/`) reads its own `data.json`, which its daily task fills from the published status: `ds`, `systemcore` and `mrclib`, each also with `Simulated` and `RobotTested` after the name (`Verified` is the old name of `Simulated`), and `checked_at`. It shows "Outdated" when `checked_at` is more than 36 hours old. Pass that file as `--state` and the checker takes its simulated versions and history from it.

To re-record the expectation after a confirmed hardware test on a new version:

```bash
python3 tools/protocol-watch/check.py --record-trace --mrclib <version> --out /dev/null
```
