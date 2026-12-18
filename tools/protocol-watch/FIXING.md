# What the daily protocol watch may fix on its own

In short: when the result is orange or red, the run fixes what it may and opens a draft PR. For everything it cannot fix and open a PR for, it opens an issue. Both carry the `report_md` block from `status.json`: the Driver Station, Systemcore and mrclib versions tested and last verified, with links to their releases.

The scheduled run tests the newest Fether code on `main` every morning (`check.py --daily`). When the result is orange or red, it may open **one draft pull request** with a fix, but only for the kinds of problem below, and only with evidence that the fix works. Anything else is reported on the widget and left for a person.

## May fix

1. **A decode difference the simulated daemon proves.** The conformance trace differs from `expected_trace.json` and the new daemon's own output shows exactly what it expects instead (an axis order, a button bit position, a scale, a descriptor field). The fix changes `DSProtocol.swift` / `DSConsole.swift` encoding to match, and is done only if, after the change, `check.py --daily` shows no red finding against the newest mrclib.
2. **The checker itself broke because upstream moved.** A tag naming scheme, a Maven path, a changelog layout or an mrclib header location changed and `check.py` can no longer read it. The fix is in `tools/protocol-watch/` only.
3. **Fether's own tests broke for a reason outside the protocol** (a toolchain or compiler change), when the fix is small and does not change behavior.
4. **Docs after a green result.** When new releases come back green, the README's "Driver Station protocol" and "Known issues" sections may be updated to name the versions now checked, and `baseline.json` advanced to them.

## Never fix, only report

- Anything that needs a capture of the official Driver Station to know the right answer (a new tag, a new handshake, a field whose meaning is not shown by the daemon). Today's example: the 2027.1 daemon logs the TCP hello `0xfe` as an unknown tag, but nothing shows what replaces it
- The five safety layers in the README, e-stop, FMS-attached, timed-match, restart-code or reboot bits, the neutral latch, timeouts and watchdog handling
- Re-recording `expected_trace.json`, which needs a confirmed hardware test
- Anything that only turns green by loosening a check, skipping a test or widening what counts as passing

## Every fix PR

- A **draft** PR from a branch named `protocol-watch/fix-YYYYMMDD` into `main`. If a PR whose branch starts with `protocol-watch/` is already open, push to that branch instead of opening another
- Before pushing: `swift test` in `ios/Packages/FetherCore` passes and `check.py --daily` shows no red finding
- The body starts with the `report_md` block from `status.json` (the versions tested, with links), then says what changed upstream, the evidence (the finding lines before and after, the daemon log lines), what was changed and what still needs a person (for an encoding change: a hardware test on a robot)
- No merge, no approval and no change to other branches
- While such a PR is open and `check.py --daily` on its branch shows no red, the widget shows **yellow** ("Fix ready"). After you merge it, the next run tests `main` and the widget goes green if the fix holds

## Every issue

Opened when the result is orange or red and the run could not fix the problem and open a PR (it is on the "Never fix" list, the fix did not pass, or GitHub refused the push).

- Label `protocol-watch` (create it if missing, color `fbca04`). Title: `Protocol watch: ` and the widget's headline, such as `Protocol watch: 2027.1 needs a look`
- One open issue at a time. If an open issue has the label, do not open another: add a comment only when the findings or the versions changed since its last report, with the same parts as below
- The body: the `report_md` block from `status.json`; the red and orange findings, word for word; why it was not fixed automatically (the line of this file that rules it out, or the error); and what a person needs to do (for example, capture the official Driver Station on the new version and compare with the README's protocol tables)
- Close no issue yourself, unless a later run is green with the same versions: then comment that the check now passes and close it
- When a fix PR covers the problem of an open issue, write `Fixes #N` in the PR body

## Test run

When a run is told it is a test of this file: open a draft PR from `protocol-watch/test-YYYYMMDD` that adds one line to the end of `tools/protocol-watch/TEST.md` (create it), and an issue titled `Protocol watch: test, safe to close`, both with the `report_md` block and the label. Then close both, delete the test branch, and leave the widget's data as the real check found it.
