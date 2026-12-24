# Release

`.github/workflows/release.yml` ships protocol-watch fixes to the App Store, and `.github/workflows/app-store-check.yml` closes their issues once the fix is live, so a finding is resolved when teams can download the fix, not when it reaches `main`.

## What happens

| Event | What the workflows do |
| --- | --- |
| You merge a `protocol-watch/fix-*` PR that changes the app (anything under `ios/`) | The gate checks that you tested it on a robot (below). Then the release waits for your approval in the `app-store` environment, and runs the steps below |
| You merge a `protocol-watch/fix-*` PR that does not change the app | Closes its issues: there is nothing to ship. If it is labelled `needs-robot-test`, it passes the gate first |
| Any other push to `main` | Nothing |
| Every two hours (`app-store-check.yml`), while a shipped fix is waiting (otherwise the run stops after one quick check) | Reads the version the public App Store lookup serves (`itunes.apple.com/lookup`, US storefront). Closes each `awaiting-release` issue whose version is at or below it, and changes that version's GitHub release to "live on the App Store". Writes App Review's state on the GitHub release, and comments once on the issues if it rejected the version, also while the store serves nothing yet. If Apple refuses the key, what is live is still closed and marked, and the job fails |
| Release run by hand (Actions, Release, Run workflow) | With **dry run** ticked (the default): archive and sign only, to check signing. Unticked: a full release of `main`, through the same gate |

The workflows also start the protocol watch, so that https://fether.zadelobo.com/status follows within minutes instead of the next morning, when:

- a fix PR is merged, or the gate refuses it (`watch-merge`, before your approval)
- the release job ends, submitted or failed, but not a dry run (`watch-release`)
- the two-hourly check finds a version live or rejected, or resubmitted after a rejection (`watch-live`)

Those three jobs can start workflows and nothing else.

Only PRs that count as fix PRs in `../protocol-watch/trust.py` start a release: from this repository, by an allowlisted author.

### Who starts the two-hourly check

The site's Worker does, from a Cloudflare Cron Trigger (`worker/app-store-check.ts` in `fether-site`; its README has the token). GitHub's own schedule cannot be relied on: from December 20 to 24, 2026 it started 15 of about 54 runs, 3.5 to 10 hours apart, and a dropped run leaves no trace. The schedule in `app-store-check.yml` stays as a backup. To check at once, run **App Store check** by hand: it takes no inputs and ships nothing.

## The gate

A PR that changes the app, or is labelled `needs-robot-test`, ships only when it carries the label `robot-tested`, added by `zadelobo` after the PR's last commit. The workflow reads who added it and when from GitHub's issue events, and compares that with the head commit's committer date and with any force-push GitHub saw. If the label was removed and added again, the last time counts.

When it refuses, the job fails, the PR gets one comment that says why, its issues are left alone, and the daily status turns to "attention". Test the change on a robot, add the label (remove it first if it is already on), and use **Re-run failed jobs**.

A release run by hand checks every PR merged since the last release the same way, and refuses a commit that changes the app without a PR. To ship anyway, give an `override_reason`: it is written to the job summary and to the GitHub release.

An automatic release checks only the fix PR itself, but ships everything on `main`. The job summary and the GitHub release list every commit since the last release and mark those that change the app: read that list before you approve.

## What's New

Before the approval, the `notes` job has Claude write What's New from the net change to the app since the last release. [WHATS_NEW.md](WHATS_NEW.md) says how: edit it to change the style. Claude can only read files in that job. `issues.py notes` checks the answer (length, no links, issue numbers or internal names) and lays it out as plain text.

The run's summary shows the text exactly as it will be published. Read it before you approve. If it is wrong, reject the approval and re-run the job `notes` for a new one. If Claude fails or its text does not pass the check, the summary says so and a fixed line is used, so a release never waits on Claude.

A dry run writes the text too, without publishing it.

## The steps, and re-running them

1. **Version**: the patch after the newest of the last `v*` tag and every version App Store Connect has finished with, so 1.0.0 becomes 1.0.1. If `MARKETING_VERSION` in `ios/project.yml` is ahead of that, it is used instead: set it to start a new minor or major version, such as 1.1.0. A version that is still editable there never shipped, so its number is used again
2. **Archive**, then **export and upload**
3. **Submit for review**, released automatically once approved, to everyone at once. For a risky change, tick **phased** on a hand-run release: automatic updates then reach users over 7 days, you can pause that in App Store Connect, and anyone can still update by hand at once. What's New is the text you read before approving (below)
4. **Tag** the commit `v<version>` and publish the **GitHub release** "Fether <version>"
5. Label the issues **`awaiting-release`**, reopening any the merge closed

Nothing public says that a version ships before it is submitted.

Each finished step is recorded as a commit status named `release/app-store` on the commit that ships, such as `version=1.0.1 build=57.1 step=uploaded`: pending while it runs, success at the end, failure when it stops. You can see it beside the commit on GitHub, or with `gh api repos/zadelobo/Fether/commits/<sha>/statuses`. After a failure use **Re-run failed jobs**, which reads it and picks up:

| It stopped | The re-run |
| --- | --- |
| Before the upload | Keeps the version and builds again, with a new build number |
| After the upload | Finds the build in App Store Connect and submits it. If Apple refused the build, builds again |
| Halfway through submitting | Finishes the submission it left |
| After the submission | Sees that this build is submitted, and publishes what is missing: the release, the labels |

A re-run of a commit that a newer release already carries stops at once, so it cannot replace a newer build.

A newer fix that arrives while an older version is still waiting for or in review cancels that submission and takes its place: everything on `main` is in the newer build. A version that Apple approved but that is not yet released stops the workflow with a message; release it in App Store Connect and re-run.

The protocol watch (`../protocol-watch/github_report.py`) reads the same commit status. It keeps a merged fix's issues open while the release is under way, shows blue while it waits, and attention when it failed.

## Setup

Two App Store Connect API keys (Users and Access, Integrations, App Store Connect API), one for each environment (Settings, Environments), both limited to the `main` branch:

| Environment | Protection | Key's role | Why |
| --- | --- | --- | --- |
| `app-store` | Required reviewer: you | App Manager, with access to cloud-managed distribution certificates (Admin if signing still refuses) | Uploads, creates versions, submits |
| `app-store-read` | None, since it runs every two hours | The lowest role that can read the app's versions. Try Developer first, and check the job's log | Reads the state of versions |

Secrets in both: `ASC_KEY_P8` (the whole text of `AuthKey_<KEY ID>.p8`, including the BEGIN and END lines) and `ASC_ISSUER_ID` (shown above the key list). In `app-store` also `APPLE_TEAM_ID` (the 10-character team ID, under Membership details). A variable `ASC_KEY_ID` in each names its key; without one the workflow uses `VYUCJU3KXA`. The app's Apple ID (`6848372530`) is set in the workflow.

Without its secrets the `live` job of `app-store-check.yml` still closes issues, from the public lookup, but reports no rejection.

The key reaches only the steps that call Apple: version, archive, export and upload, and submit; and in `live`, one step. No step has it together with a GitHub token. The archive step compiles the app while the key file is on the machine, which is one more reason to read the commit list before you approve.

PyJWT and cryptography are pinned with hashes in `requirements.txt`, and XcodeGen with its digest in `install_xcodegen.sh`.

## Limits

- App Review is a person at Apple; its time is not in our hands. An expedited review is requested by hand at developer.apple.com
- The public lookup trails "Ready for Distribution" by up to several hours (widely reported), so an issue may close a few hours after Apple's email
- "Live" means downloadable. Teams with automatic updates off keep the old version until they update, the others get it when their phone next checks, and a phased release spreads that over 7 days
- A commit's date is set by whoever makes it. Someone with write access could push a commit with an old date after your `robot-tested` label without a force-push, and the gate would not notice. Only you and the bots have write access
- If you turn down the approval, the status stays blue: GitHub runs no step that could record it
- A version created through the API should start from the previous version's metadata, screenshots and review notes; check that on the first release in App Store Connect
