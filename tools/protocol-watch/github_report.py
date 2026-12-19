#!/usr/bin/env python3
"""GitHub side of the protocol watch, run by .github/workflows/protocol-watch.yml.

Reads the check's status.json and, with the workflow's GITHUB_TOKEN:
- finds an open fix PR (branch protocol-watch/...); if check.py passes with no red
  on that branch (pr-status.json, written by the workflow), the status becomes yellow
- orange or red without such a PR: opens the protocol-watch issue, or comments on
  the open one when the findings or versions changed
- green: closes the open protocol-watch issue with a comment
Writes final.json: status.json plus "github": {"issue", "pr", ...} and the final status.

    github_report.py report --status status.json [--pr-status pr-status.json] --out final.json
    github_report.py find-pr            prints the open fix PR's branch, or nothing
    github_report.py test --status status.json
        opens a draft PR from protocol-watch/test-<run> and a test issue, both with
        the report block, then closes both and deletes the branch
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

REPO = os.environ.get("GITHUB_REPOSITORY", "zadelobo/Fether")
API = f"https://api.github.com/repos/{REPO}"
LABEL = "protocol-watch"
ROBOT_LABEL = "needs-robot-test"
RUN_URL = (f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{REPO}/actions/runs/"
           f"{os.environ.get('GITHUB_RUN_ID', '')}")


def gh(method: str, path: str, body: dict | None = None):
    req = urllib.request.Request(
        path if path.startswith("http") else API + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}",
                 "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
                 "User-Agent": "fether-protocol-watch"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            data = r.read()
            return json.loads(data) if data else None
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:300]}") from None


def summary(text: str) -> None:
    print(text)
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a") as f:
            f.write(text + "\n")


def ensure_label() -> None:
    try:
        gh("GET", f"/labels/{LABEL}")
    except RuntimeError:
        gh("POST", "/labels", {"name": LABEL, "color": "fbca04", "description": "Daily protocol watch"})


def problems(status: dict) -> list[dict]:
    return [f for f in status.get("findings", []) if f["level"] in ("red", "orange")]


def fingerprint(status: dict, pr_state=None) -> str:
    # The fix step's outcome is part of it, so the first real attempt is reported once.
    notes = os.environ.get("ATTEMPT_NOTES", "")
    attempted = os.environ.get("CLAUDE_OUTCOME", "") not in ("", "skipped") and bool(notes) and os.path.exists(notes)
    # A change in the fix PR (opened, findings cleared, robot test needed) is reported too.
    key = json.dumps([sorted(f["text"] for f in problems(status)), status.get("latest", {}), attempted, pr_state],
                     sort_keys=True)
    return hashlib.sha256(key.encode()).hexdigest()[:12]


def open_fix_pr() -> dict | None:
    for pr in gh("GET", "/pulls?state=open&per_page=100") or []:
        if pr["head"]["ref"].startswith("protocol-watch/") and not pr["head"]["ref"].startswith("protocol-watch/test-"):
            return pr
    return None


def open_issue() -> dict | None:
    for it in gh("GET", f"/issues?state=open&labels={LABEL}&per_page=100") or []:
        if "pull_request" not in it and not it["title"].startswith("Protocol watch: test"):
            return it
    return None


def issue_body(status: dict, why: str, fp: str = "") -> str:
    lines = [status.get("report_md", ""), "", "### Findings", ""]
    lines += [f"- **{f['level']}**: {f['text']}" for f in problems(status)] or ["- (none)"]
    lines += ["", "### Fix attempt", "", why, "",
              "### What a person needs to do", "",
              "Check each finding against `tools/protocol-watch/FIXING.md`. For a protocol change, capture the "
              "official Driver Station on the new version and compare with the README's protocol tables, then "
              "confirm on a robot.", "",
              f"[Workflow run]({RUN_URL})", "", f"<!-- protocol-watch:fp={fp} -->"]
    return "\n".join(lines)


def report(args) -> int:
    status = json.load(open(args.status))
    pr_status = json.load(open(args.pr_status)) if args.pr_status and os.path.exists(args.pr_status) else None
    result = {"issue": None, "pr": None, "notes": []}
    final = dict(status)

    pr = open_fix_pr()
    if pr:
        result["pr"] = {"number": pr["number"], "url": pr["html_url"], "title": pr["title"], "branch": pr["head"]["ref"]}
        # Yellow only when the fix clears everything: on the PR's branch the check finds no red or orange.
        left = [f for f in (pr_status or {}).get("findings", []) if f["level"] in ("red", "orange")]
        result["pr"]["findings_left"] = len(left) if pr_status else None
        # ...and only when it needs no test on a physical robot: no needs-robot-test label, and no change to
        # the app or its protocol code (anything under ios/), which only a robot can confirm.
        labels = [l["name"] for l in pr.get("labels", [])]
        files = [f["filename"] for f in gh("GET", f"/pulls/{pr['number']}/files?per_page=100") or []]
        robot = ROBOT_LABEL in labels or any(f.startswith("ios/") for f in files)
        result["pr"]["needs_robot_test"] = robot
        if pr_status and status["status"] in ("orange", "red") and not left and not robot:
            final["status"] = "yellow"
            final["headline"] = f"Fix PR #{pr['number']} is ready to merge"
            if final.get("history"):
                final["history"][-1]["status"] = "yellow"

    issue = open_issue()
    if final["status"] in ("orange", "red"):
        ensure_label()
        outcome = os.environ.get("CLAUDE_OUTCOME", "")
        notes_path = os.environ.get("ATTEMPT_NOTES", "")
        notes = open(notes_path).read().strip() if notes_path and os.path.exists(notes_path) else ""
        if pr and result["pr"].get("needs_robot_test") and not left:
            why = (f"Fix PR #{pr['number']} clears every finding in the simulated check, but it needs a test on a "
                   "physical robot before it can be trusted (it changes the app's protocol code, or is labelled "
                   f"`{ROBOT_LABEL}`). Test it on a robot, then merge.")
        elif pr:
            left_txt = "".join(f"\n- **{f['level']}**: {f['text']}" for f in left) if pr_status else ""
            why = (f"Fix PR #{pr['number']} is open, but it does not clear every finding: on its branch "
                   f"`check.py --daily` still reports these:{left_txt or ' (the branch could not be checked)'}")
        elif outcome in ("", "skipped"):
            why = ("No fix was attempted: the Claude Code step is not set up. Add an `ANTHROPIC_API_KEY` or "
                   "`CLAUDE_CODE_OAUTH_TOKEN` repository secret, or run `/install-github-app` in Claude Code.")
        elif outcome == "failure":
            why = "The Claude Code fix step failed to run to the end. See the workflow run log."
        elif not notes:
            why = ("The Claude Code step ran but left no attempt notes, so no fix was attempted. The action skips itself "
                   "when the workflow file differs from the one on the default branch; see the workflow run's annotations.")
        else:
            why = "Claude Code attempted a fix, but no attempt passed the tests and the check, so no PR was opened."
        if notes:
            why += "\n\n<details><summary>What was attempted</summary>\n\n" + notes[:6000] + "\n\n</details>"
        prs = result.get("pr") or {}
        pr_state = [prs.get("number"), prs.get("findings_left"), prs.get("needs_robot_test")] if prs else None
        fp = fingerprint(status, pr_state)
        if not issue:
            issue = gh("POST", "/issues", {"title": f"Protocol watch: {final['headline'][:80]}",
                                           "body": issue_body(status, why, fp), "labels": [LABEL]})
            summary(f"Opened issue #{issue['number']}: {issue['html_url']}")
        else:
            seen = issue.get("body") or ""
            for c in gh("GET", f"/issues/{issue['number']}/comments?per_page=100") or []:
                seen += c.get("body") or ""
            if f"protocol-watch:fp={fp}" not in seen:
                gh("POST", f"/issues/{issue['number']}/comments", {"body": "The findings, versions or fix PR changed.\n\n" + issue_body(status, why, fp)})
                summary(f"Updated issue #{issue['number']}")
            else:
                summary(f"Issue #{issue['number']} already has these findings")
        result["issue"] = {"number": issue["number"], "url": issue["html_url"], "title": issue["title"]}
    elif issue and final["status"] == "green":
        gh("POST", f"/issues/{issue['number']}/comments",
           {"body": f"The daily check now passes on `main`.\n\n{status.get('report_md', '')}\n\n[Workflow run]({RUN_URL})"})
        gh("PATCH", f"/issues/{issue['number']}", {"state": "closed", "state_reason": "completed"})
        summary(f"Closed issue #{issue['number']}: the check passes")

    final["github"] = result
    json.dump(final, open(args.out, "w"), indent=2)
    summary(f"Status: **{final['status']}**, {final['headline']}")
    return 0


def find_pr(_args) -> int:
    pr = open_fix_pr()
    if pr:
        print(pr["head"]["ref"])
    return 0


def test(args) -> int:
    """Open a draft PR and an issue as the daily run would, then close both and delete the branch."""
    status = json.load(open(args.status))
    run = os.environ.get("GITHUB_RUN_ID", "local")
    branch = f"protocol-watch/test-{run}"
    note = "> **Test, safe to close.** Opened by the protocol watch workflow to confirm it can open PRs and issues. It closes them right away."
    steps, ok = [], True

    def step(name, fn):
        nonlocal ok
        try:
            out = fn()
            steps.append(f"ok: {name}" + (f" ({out})" if isinstance(out, str) else ""))
            return out
        except Exception as e:
            ok = False
            msg = f"{name} failed: {e}".replace("\n", " ")
            steps.append("FAILED: " + msg)
            print(f"::error::{msg}")
            return None

    sh = lambda *c: subprocess.run(c, check=True, capture_output=True, text=True)
    step("label", ensure_label)

    def push():
        sh("git", "checkout", "-q", "-b", branch)
        with open("tools/protocol-watch/TEST.md", "a") as f:
            f.write(f"Protocol watch test, run {run}. Safe to delete.\n")
        sh("git", "add", "tools/protocol-watch/TEST.md")
        sh("git", "-c", "user.name=github-actions[bot]", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com",
           "commit", "-q", "-m", "Protocol watch test: one line in TEST.md")
        sh("git", "push", "-q", "origin", branch)
        return branch
    pushed = step("push test branch", push)
    body = f"{note}\n\n{status.get('report_md', '')}\n\n[Workflow run]({RUN_URL})"
    pr = step("open draft PR", lambda: gh("POST", "/pulls", {"title": "Protocol watch: test PR, safe to close", "head": branch,
              "base": os.environ.get("BASE_BRANCH", "main"), "draft": True, "body": body})) if pushed else None
    issue = step("open issue", lambda: gh("POST", "/issues", {"title": "Protocol watch: test, safe to close", "labels": [LABEL], "body": body}))
    if pr:
        steps.append(f"PR #{pr['number']} {pr['html_url']}")
        step("label PR", lambda: gh("POST", f"/issues/{pr['number']}/labels", {"labels": [LABEL]}) and None)
        step("close PR", lambda: gh("PATCH", f"/pulls/{pr['number']}", {"state": "closed"}) and None)
    if issue:
        steps.append(f"issue #{issue['number']} {issue['html_url']}")
        step("close issue", lambda: gh("PATCH", f"/issues/{issue['number']}", {"state": "closed", "state_reason": "not_planned"}) and None)
    if pushed:
        step("delete test branch", lambda: gh("DELETE", f"/git/refs/heads/{branch}"))
    print("::notice::" + " | ".join(steps))
    summary("### Protocol watch test\n\n" + "\n".join(f"- {s}" for s in steps))
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("report")
    r.add_argument("--status", required=True)
    r.add_argument("--pr-status")
    r.add_argument("--out", required=True)
    sub.add_parser("find-pr")
    t = sub.add_parser("test")
    t.add_argument("--status", required=True)
    args = ap.parse_args()
    return {"report": report, "find-pr": find_pr, "test": test}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
