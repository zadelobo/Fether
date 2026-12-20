# Release

`.github/workflows/release.yml` ships protocol-watch fixes to the App Store and closes their issues once the fix is live, so a finding is resolved when teams can download the fix, not when it reaches `main`.

## What happens

| Event | What the workflow does |
| --- | --- |
| You merge a `protocol-watch/fix-*` PR that changes the app (anything under `ios/`) | Labels the issues the PR references (`Refs #N`) `awaiting-release`, reopening any the merge closed. Bumps the patch version (the newest of the last `v*` tag and every version App Store Connect knows, so 1.0.0 becomes 1.0.1), publishes the GitHub release "Fether <version>" tagged `v<version>` on the merge commit (like `v1.0.0`, at merge time), archives and signs on a macOS runner, uploads, and submits it for review with release type "automatically after approval" and no phased release |
| You merge a `protocol-watch/fix-*` PR that does not change the app | Closes its issues: there is nothing to ship |
| Any other push to `main` | Nothing |
| Every two hours, while a shipped fix is waiting (otherwise the run stops after one quick check) | Reads the version the public App Store lookup serves (`itunes.apple.com/lookup`, US storefront). Closes each `awaiting-release` issue whose version is at or below it, with a "Live on the App Store" comment, and changes that version's GitHub release from "submitted to App Review" to "live on the App Store". If App Review rejected the version, comments once with the state |
| Run by hand (Actions, Release, Run workflow) | With **dry run** ticked (the default): archive and sign only, to check signing. Unticked: a full release of `main`, with a bare `v<version>` tag and no GitHub release or issues |
| A re-run of a failed release | Keeps the version already tagged on that merge commit, so a failed build never skips a number |

A newer fix that arrives while an older version is still waiting for or in review cancels that submission and takes its place: everything on `main` is in the newer build. A version that Apple approved but that is not yet released stops the workflow with a message; release it in App Store Connect and re-run.

The protocol watch (`tools/protocol-watch/github_report.py`) leaves `awaiting-release` issues alone: it no longer closes them as "No longer seen" when the finding disappears from `main`.

## Setup

An App Store Connect API key (Users and Access, Integrations, App Store Connect API) with the App Manager role. Cloud-managed signing may need Admin, or App Manager with access to cloud-managed distribution certificates. In the repository, create the environment `app-store` (Settings, Environments) limited to the `main` branch, and add three secrets to it:

| Secret | Value |
| --- | --- |
| `ASC_KEY_P8` | The whole text of `AuthKey_<KEY ID>.p8`, including the BEGIN and END lines |
| `ASC_ISSUER_ID` | The issuer ID shown above the key list |
| `APPLE_TEAM_ID` | The 10-character team ID (Membership details) |

The key ID (`VYUCJU3KXA`) and the app's Apple ID (`6848372530`) are not secret and are set in the workflow. Only this workflow reads the key; the protocol watch's Claude step never sees it.

## Limits

- App Review is a person at Apple; its time is not in our hands. An expedited review is requested by hand at developer.apple.com
- The public lookup trails "Ready for Distribution" by up to several hours (widely reported), so an issue may close a few hours after Apple's email
- "Live" means downloadable. Teams with automatic updates off keep the old version until they update
- What's New is a fixed line ("Keeps Fether working with the latest FIRST Driver Station and Systemcore releases"). A version created through the API should start from the previous version's metadata, screenshots and review notes; check that on the first release in App Store Connect
