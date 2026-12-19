# How the daily protocol watch fixes what it finds

In short: when the check finds that Fether needs a fix for the latest release, the run **always attempts one**. A fix that the check confirms goes up as a draft PR. When no fix PR clears the problem, it opens an issue that says what was tried and why it failed. Both carry the `report_md` block from `status.json`: the Driver Station, Systemcore and mrclib versions tested and last verified, with links to their releases.

The workflow tests the newest Fether code on `main` every morning (`check.py --daily`). Nothing it does is merged without you.

## Colors

| Color | Meaning |
| --- | --- |
| green | Up to date: Fether works with the current versions. The check finds nothing to fix |
| yellow | A minor change, confirmed by the check: a fix PR is open, the check on its branch finds nothing left to fix, and it needs no physical robot test. Merge it |
| orange | A major change: a fix PR is open and the check on its branch finds nothing left to fix, but it needs a physical robot test before you approve it (labelled `needs-robot-test`, or it changes anything under `ios/`) |
| red | A fix is needed and no PR clears it, for any reason: no attempt passed, the fix step is not set up, GitHub refused the push, or the check itself could not run. An issue is opened |

## What needs a fix

The check sorts its findings into levels. Only these three need a fix:

- `break`: Fether no longer works with the new release (rejected packets, no enable, a joystick step that decodes differently, missing console, no watchdog cut-off, Fether's own tests failing)
- `change`: the new release behaves differently in the test and Fether should follow (a new daemon message such as an unknown tag, a slower watchdog, op-mode handling)
- `error`: the check itself could not run

Everything else is `info`: context for a person, such as new versions, changelog lines that mention the Driver Station, the version mismatch between the image and the newest public Driver Station, and header or API version changes that did not change what the test sees. Info never needs a fix and never changes the color.

## One PR or issue per problem

A problem is the set of findings that need a fix together with the versions tested. Each issue and fix PR is marked with that problem's key. While an issue or fix PR for a problem is still open (you have not closed or merged it yet), the run makes **no new fix attempt and opens no new PR or issue** for the same problem. The issue only gets a comment when something about it changes. A new attempt happens when the findings or versions change, after you close or merge the open one, or after you close a fix PR for the problem (closing a fix PR asks for another try, even while its issue stays open). An open fix PR with no marker counts as the same problem.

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

## Every issue

Opened when the status is red: a fix is needed and no fix PR clears it (no attempt passed, the Claude Code step is not set up, GitHub refused the push, or the check could not run). While a fix PR is yellow or orange, the open issue gets a comment pointing to it and stays open until a run on `main` is green.

- Label `protocol-watch` (create it if missing, color `fbca04`). Title: `Protocol watch: ` and the headline, such as `Protocol watch: Fether needs a fix, no fix PR yet`
- One open issue at a time. If an open issue has the label, do not open another: add a comment only when the findings or the versions changed since its last report, with the same parts as below
- The body: the `report_md` block from `status.json`; the findings that need a fix, word for word; what was attempted and why it did not pass (from the attempt notes the fix step writes), or that no attempt ran and why; and what a person needs to do (for example, capture the official Driver Station on the new version and compare with the README's protocol tables)
- Close no issue yourself, unless a later run is green with the same versions: then comment that the check now passes and close it
- When a fix PR covers the problem of an open issue, write `Fixes #N` in the PR body

## Test run

When a run is told it is a test of this file: open a draft PR from `protocol-watch/test-YYYYMMDD` that adds one line to the end of `tools/protocol-watch/TEST.md` (create it), and an issue titled `Protocol watch: test, safe to close`, both with the `report_md` block and the label. Then close both, delete the test branch, and leave the widget's data as the real check found it.
