# Contributing to Fether

Thanks for helping. Fether enables and drives real robots, so a small change can move a heavy machine near people. Please read the safety rules before you change code.

## Ways to help

- **Report a bug** or **suggest a feature** with the issue forms. Security and safety problems go to [SECURITY.md](SECURITY.md) instead
- **Test on a robot.** Results from hardware we don't have are very useful, above all an official Systemcore ([#41](https://github.com/zadelobo/Fether/issues/41))
- **Fix something.** For anything larger than a small fix, open an issue first, so that nobody writes code that can't be merged

## Safety rules

The six layers in the README's [Safety model](README.md#safety-model) must keep working. A PR may not:

- Send Enabled without a fresh reply from the robot, or keep it on after a reconnect, a lost link, a mode change, robot code stopping, the app freezing, or the app leaving the foreground
- Remove or weaken the neutral latch, the timeouts, or the disabled packet sent when the app leaves the foreground
- Make it possible to send FMS attached, timed match, e-stop, or the restart-code and reboot requests
- Make Disable slower or harder to reach, or make the enabled, disabled and disconnected states harder to tell apart
- Skip, delete or loosen a test that checks any of these

If you think one of these should change, open an issue and explain why before you write code.

## Protocol rules

What Fether knows about the Driver Station protocol comes from network captures, the robot's own logs, and the public headers. Keep it that way:

- **Never disassemble, decompile or inspect** mrclib, the Systemcore image, the Driver Station or any other binary, with a tool or with a program written for it. Don't submit anything learned that way
- Say how you know something. Mark it **confirmed** only when you checked it against a robot or its logs, and **inferred** otherwise, as the README's tables do
- Remove team names, passwords and other private data from captures and logs before you attach them

## Set up

| To work on | You need |
| --- | --- |
| The app (`ios/Fether/`) | A Mac with Xcode, and `brew install xcodegen`. Then see [Build and run](README.md#build-and-run) |
| The protocol (`ios/Packages/FetherCore/`) | Swift 6 on macOS or Linux. No iPhone or robot |
| The tools and workflows (`tools/`, `.github/`) | Python 3.13 and Node |

You don't need a robot for most changes: the app runs in the Simulator, and FetherCore's tests use a fake robot.

While you develop, turn off **Settings › Count My Team**. Your build otherwise reports the team number you enter to the real adoption counter.

## Check your change

Run the ones for the parts you changed. CI runs all of them on every PR.

```bash
(cd ios/Packages/FetherCore && swift test)
```

```bash
pip install -r tools/tests/requirements.txt
pytest tools/tests && node --test tools/tests/widget.test.mjs
```

```bash
brew install actionlint shellcheck   # on a Mac, the linters must be installed first
tools/ci/lint.sh
```

Add a test for a change in FetherCore or `tools/`. The app itself has no tests yet, so say in the PR what you checked by hand.

## Testing on a robot

You don't need a robot to open a PR. Say in it what you did and didn't test. `zadelobo` arranges the robot test for changes that need one and adds the `robot-tested` label, which counts only from them.

If you do test on a robot: wheels off the ground, people clear, and someone ready to cut the power. Fether has no e-stop.

## Pull requests

- Branch from `main` and keep each PR to one change
- Fill in the PR form. Include screenshots for a change you can see
- CI may wait for approval on your first PR. The automatic Claude review is skipped on PRs from forks; a person reviews every PR
- AI tools are fine. You are responsible for what you submit: read it, test it, and make sure that the tool followed the rules above
- Update the README when behavior changes

Merging a PR does not publish it. `zadelobo` decides when a version goes to the App Store.

## License

Contributions are licensed under the [Apache License 2.0](LICENSE), like the rest of Fether. The name and logo are not: see [NOTICE](NOTICE). By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
