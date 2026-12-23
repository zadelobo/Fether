# Reporting security and safety problems

Report these privately, not in a public issue: open the [Security tab](https://github.com/zadelobo/Fether/security/advisories/new) and choose **Report a vulnerability**.

Use it for anything that could:

- Move a robot, or keep it enabled, when the driver didn't ask for it
- Stop Disable from working, or show the wrong state
- Let someone else on the network control the robot through Fether
- Expose a password or other private data
- Misuse this repository's workflows, or the adoption counter in `worker/`

**If a robot is unsafe right now, cut its power first.** Fether has no e-stop.

Please include the Fether version (Settings › About), the Systemcore and WPILib versions, what happened, and the steps to repeat it. Attach the log from the Log tab's Share button if you can, without passwords.

Fether is maintained by volunteers, so there is no promised response time. Fixes are made for the newest version on the App Store only.

Problems in Systemcore, WPILib or the official Driver Station belong to their own maintainers.
