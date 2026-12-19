# How the daily protocol watch fixes what it finds

In short: when the result is orange or red, the run **always attempts a fix** for every red and orange finding. A fix that passes the check goes up as a draft PR. When no attempt passes, or a finding has no code fix in Fether, it opens an issue that says what was tried and why it failed. Both carry the `report_md` block from `status.json`: the Driver Station, Systemcore and mrclib versions tested and last verified, with links to their releases.

The workflow tests the newest Fether code on `main` every morning (`check.py --daily`). Nothing it does is merged without you.

## Always attempt

For each red or orange finding, find the cause and make the smallest change that addresses it, in Fether (`ios/`) or in the checker (`tools/protocol-watch/`). Use what the run can see: the daemon's own log lines and decoded output in the conformance run, the mrclib headers (`DsComms.h`, `DsCommsControl.h`) and library strings of the old and new versions, the Systemcore changelog, and the README's protocol tables. Examples:

- **A decode difference** the simulated daemon shows: change the encoding in `DSProtocol.swift` / `DSConsole.swift` to what it now expects
- **An unknown or rejected tag** (such as the TCP hello `0xfe` in 2027.1): look in the new mrclib for what it accepts instead, and change what Fether sends while keeping older Systemcore images working (send the old form only where the old daemon needs it, or both if harmless). State plainly what is inferred
- **A version mismatch or changelog note** with no code cause in Fether: update the README's "Driver Station protocol" and "Known issues" sections so they describe the new behavior and what still needs checking
- **The checker broke** because upstream moved (tag names, Maven paths, changelog layout): fix `tools/protocol-watch/`
- **Fether's own tests broke** for a reason outside the protocol: fix them without changing behavior
- **Green with new versions**: update the README and advance `baseline.json` to the versions now checked

A fix counts as passing when `swift test` in `ios/Packages/FetherCore` passes, `check.py --daily` shows no red finding, and the finding it targets is gone (or, for a docs-only change, the change describes it accurately).

## Hard limits

These hold even while attempting a fix, because without them a check could pass by cheating or a robot could move unsafely:

- Do not weaken the five safety layers in the README: e-stop, FMS-attached, timed-match, restart-code and reboot bits, the neutral latch, timeouts and watchdog handling
- Do not loosen a check, skip or delete a test, or widen what counts as passing
- Do not re-record `expected_trace.json` (that needs a confirmed hardware test)
- Never merge, approve, or push to `main` or any branch but the fix branch

## Every fix PR

- A **draft** PR from a branch named `protocol-watch/fix-YYYYMMDD` into `main`. If a PR whose branch starts with `protocol-watch/` is already open, push to that branch instead of opening another
- Before pushing: `swift test` in `ios/Packages/FetherCore` passes and `check.py --daily` shows no red finding
- The body starts with the `report_md` block from `status.json` (the versions tested, with links), then says what changed upstream, the evidence (the finding lines before and after, the daemon log lines), what was changed, what is inferred rather than proven, and what still needs a person (for an encoding change: a hardware test on a robot)
- Add the label `needs-robot-test` (create it if missing, color `d93f0b`) when the change can only be confirmed on a physical robot: any change to the app or its protocol code under `ios/`, or anything inferred rather than proven. The workflow treats every change under `ios/` as needing one, label or not
- No merge, no approval and no change to other branches
- While such a PR is open and `check.py --daily` on its branch shows no red and no orange finding, and the PR needs no test on a physical robot (no `needs-robot-test` label and no change under `ios/`), the widget shows **yellow** ("Fix ready"). A PR that leaves any finding (a docs-only change, for example) keeps the status orange or red, and the issue stays open and lists what is left. After you merge it, the next run tests `main` and the widget goes green if the fix holds

## Every issue

Opened when the result is orange or red and no fix attempt passed: the attempt failed the check, a finding has no code fix in Fether, the Claude Code step is not set up, or GitHub refused the push.

- Label `protocol-watch` (create it if missing, color `fbca04`). Title: `Protocol watch: ` and the widget's headline, such as `Protocol watch: 2027.1 needs a look`
- One open issue at a time. If an open issue has the label, do not open another: add a comment only when the findings or the versions changed since its last report, with the same parts as below
- The body: the `report_md` block from `status.json`; the red and orange findings, word for word; what was attempted and why it did not pass (from the attempt notes the fix step writes), or that no attempt ran and why; and what a person needs to do (for example, capture the official Driver Station on the new version and compare with the README's protocol tables)
- Close no issue yourself, unless a later run is green with the same versions: then comment that the check now passes and close it
- When a fix PR covers the problem of an open issue, write `Fixes #N` in the PR body

## Test run

When a run is told it is a test of this file: open a draft PR from `protocol-watch/test-YYYYMMDD` that adds one line to the end of `tools/protocol-watch/TEST.md` (create it), and an issue titled `Protocol watch: test, safe to close`, both with the `report_md` block and the label. Then close both, delete the test branch, and leave the widget's data as the real check found it.
