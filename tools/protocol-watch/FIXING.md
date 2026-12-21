# How the daily protocol watch fixes what it finds

In short: when the check finds that Fether needs a fix for the latest release, the run **always attempts one**. A fix that the check confirms goes up as a draft PR. When no fix PR clears the problem, it opens an issue that says what was tried and why it failed. Both carry the `report_md` block from `status.json`: the Driver Station, Systemcore and mrclib versions tested and last verified, with links to their releases.

The workflow tests the newest Fether code on `main` every morning (`check.py --daily`). Nothing it does is merged without you.

## Colors

| Color | Meaning |
| --- | --- |
| green | Up to date: Fether works with the current versions. The check finds nothing to fix |
| blue | The check finds nothing to fix, but a merged fix is not in the App Store build yet: it is waiting for App Review or release (`.github/workflows/release.yml`). Goes green once the App Store serves it |
| yellow | A minor change, confirmed by the check: a fix PR is open, the check on its branch finds nothing left to fix, and it needs no physical robot test. Merge it |
| orange | A major change: a fix PR is open and the check on its branch finds nothing left to fix, but it needs a physical robot test before you approve it (labelled `needs-robot-test`, or it changes anything under `ios/`) |
| red | A fix is needed and no PR clears it, for any reason: no attempt passed, the fix step is not set up, GitHub refused the push, or the check itself could not run. An issue is opened |

## What needs a fix

The check sorts its findings into levels. Only these three need a fix:

- `break`: Fether no longer works with the new release (rejected packets, no enable, a joystick step that decodes differently, missing console, no watchdog cut-off, Fether's own tests failing)
- `change`: the new release behaves differently in the test and Fether should follow (a new daemon message such as an unknown tag, a slower watchdog, op-mode handling)
- `error`: the check itself could not run

Everything else is `info`: context for a person, such as new versions, changelog lines that mention the Driver Station, the version mismatch between the image and the newest public Driver Station, and header or API version changes that did not change what the test sees. Info never needs a fix and never changes the color.

## One issue per problem

A problem is one finding that needs a fix (for example "New daemon message during the test: Unknown Tag 254"), whatever release it is seen in. Each issue and fix PR is marked with the findings it tracks.

| What the newest releases do | What happens on GitHub |
| --- | --- |
| A new finding appears | One new issue for it, titled `Protocol watch (2027.1): <finding>` |
| A finding is still there in a new release | A "Still present" comment on its issue, with the new version table, and the new version labels |
| A finding is still there, same versions | Nothing. No new fix attempt, PR or issue |
| A finding is gone, after a check that ran fully | Its issue is closed with a "No longer seen" comment, unless a merged fix PR is shipping it (labelled `awaiting-release`) |
| A merged fix PR changed the app | Its issues stay open, labelled `awaiting-release`, until the App Store serves the version with the fix; then they close (see [Release](../release/README.md)) |
| A fixed finding comes back | A new issue that links to the old, closed one |

A fix is attempted for a finding that has no open issue yet, whose issue has not seen today's versions (a new release), or whose fix PR you closed (not merged) after the issue's last update, which asks for another try. A finding that an open fix PR covers gets no new attempt; an open fix PR with no finding marker counts as covering every finding.

Labels and milestones:

- Every issue and fix PR has `protocol-watch`. Issues also get version labels for the releases they were seen in, such as `systemcore-2027.1` and `ds-2027.0`, so you can filter by release
- Issues go in the milestone of their season, such as `2027 season`
- `needs-robot-test` marks a fix PR that only a physical robot can confirm

## Always attempt

For each finding at level `break`, `change` or `error`, find the cause and make the smallest change that addresses it, in Fether (`ios/`) or in the checker (`tools/protocol-watch/`). Use what the run can see: the daemon's own log lines and decoded output in the conformance run, the mrclib headers (`DsComms.h`, `DsCommsControl.h`) and library strings of the old and new versions, the Systemcore changelog, and the README's protocol tables. Examples:

- **A decode difference** the simulated daemon shows: change the encoding in `DSProtocol.swift` / `DSConsole.swift` to what it now expects
- **An unknown or rejected tag** (such as the TCP hello `0xfe` in 2027.1): look in the new mrclib for what it accepts instead, and change what Fether sends while keeping older Systemcore images working (send the old form only where the old daemon needs it, or both if harmless). State plainly what is inferred
- **The checker broke** because upstream moved (tag names, Maven paths, changelog layout): fix `tools/protocol-watch/`
- **Fether's own tests broke** for a reason outside the protocol: fix them without changing behavior
- **Green with new versions**: update the README and advance `baseline.json` to the versions now checked

A fix counts as passing when `swift test` in `ios/Packages/FetherCore` passes and `check.py --daily` on the fix branch finds nothing at level `break`, `change` or `error`. A docs-only change cannot clear a finding, so it never counts as a fix on its own.

## Hard limits

These hold even while attempting a fix, because without them a check could pass by cheating or a robot could move unsafely:

- Do not weaken the five safety layers in the README: e-stop, FMS-attached, timed-match, restart-code and reboot bits, the neutral latch, timeouts and watchdog handling
- Do not loosen a check, skip or delete a test, or widen what counts as passing
- Do not re-record `expected_trace.json` (that needs a confirmed hardware test)
- Never merge, approve, or push to `main` or any branch but the fix branch

## Every fix PR

- A **draft** PR from a branch named `protocol-watch/fix-YYYYMMDD` into `main`. If a PR whose branch starts with `protocol-watch/` is already open, push to that branch instead of opening another
- Before pushing: `swift test` in `ios/Packages/FetherCore` passes and `check.py --daily` on the branch finds nothing left to fix
- The body starts with the `report_md` block from `status.json` (the versions tested, with links), then says what changed upstream, the evidence (the finding lines before and after, the daemon log lines), what was changed, what is inferred rather than proven, and what still needs a person (for an encoding change: a hardware test on a robot)
- Add the label `needs-robot-test` (create it if missing, color `d93f0b`) when the change can only be confirmed on a physical robot: any change to the app or its protocol code under `ios/`, or anything inferred rather than proven. The workflow treats every change under `ios/` as needing one, label or not
- No merge, no approval and no change to other branches
- While such a PR is open and the check on its branch finds nothing left to fix, the widget shows **yellow** if it needs no robot test, or **orange** if it does (see Colors). After you merge it, the next run tests `main` and the widget goes green if the fix holds
- Merging a fix PR that changes the app ships it: `.github/workflows/release.yml` bumps the patch version, uploads the build and submits it for review, released as soon as Apple approves it. Merge only after the robot test

## Every issue

- Opened only while the status is red for its finding: no fix PR covers or clears it. While a fix PR is yellow or orange, the issue gets one comment pointing to it
- The body: the `report_md` block from `status.json` (versions tested, with links); the finding, word for word; what was attempted and why it did not pass, or why no attempt ran; and what a person needs to do
- Fix PRs write `Refs #N` for each finding's issue (the workflow gives the fix step the map in `issues.json`). Merging the fix starts an App Store release when it changes the app, and the issue closes once that version is live; a fix that does not change the app closes its issues on merge

## Test run

When a run is told it is a test of this file: open a draft PR from `protocol-watch/test-YYYYMMDD` that adds one line to the end of `tools/protocol-watch/TEST.md` (create it), and an issue titled `Protocol watch: test, safe to close`, both with the `report_md` block and the label. Then close both, delete the test branch, and leave the widget's data as the real check found it.
