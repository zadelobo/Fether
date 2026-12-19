#!/usr/bin/env python3
"""GitHub side of the protocol watch, run by .github/workflows/protocol-watch.yml.

Colors (see FIXING.md):
  green   Fether works with the current versions: the check needs no fix
  yellow  a fix is needed and a fix PR clears it, confirmed by the check on the PR's branch; no robot test needed
  orange  a fix is needed and a fix PR clears it in the check, but it needs a test on a physical robot
          (labelled needs-robot-test, or it changes anything under ios/)
  red     a fix is needed and no fix PR clears it, for any reason; an issue is opened or updated

Reads the check's status.json (green, or red when a fix is needed) and, with the workflow's GITHUB_TOKEN, looks at
the open fix PR (branch protocol-watch/...) and pr-status.json, the check run on that PR's branch.
Writes final.json: status.json plus "github": {"issue", "pr", ...} and the final color.

    github_report.py report --status status.json [--pr-status pr-status.json] --out final.json
    github_report.py find-pr            prints the open fix PR's branch, or nothing
    github_report.py should-attempt --status status.json
        prints yes, or no when an open fix PR or issue already covers this problem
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


ACTION = ("break", "change", "error")  # finding levels that need a fix


def problems(status: dict) -> list[dict]:
    return [f for f in status.get("findings", []) if f["level"] in ACTION]


def problem_key(status: dict) -> str:
    """What the problem is: the findings that need a fix and the versions tested. The same key on another day
    means the same problem."""
    key = json.dumps([sorted(f["text"] for f in problems(status)), status.get("latest", {})], sort_keys=True)
    return hashlib.sha256(key.encode()).hexdigest()[:12]


def fingerprint(status: dict, pr_state=None) -> str:
    # The problem plus the fix PR's state (opened, findings cleared, robot test needed, color): the issue gets a
    # comment only when one of these changes.
    key = json.dumps([problem_key(status), pr_state], sort_keys=True)
    return hashlib.sha256(key.encode()).hexdigest()[:12]


def thread_text(number: int, body: str | None) -> str:
    text = body or ""
    for c in gh("GET", f"/issues/{number}/comments?per_page=100") or []:
        text += c.get("body") or ""
    return text


def problem_markers(text: str) -> set[str]:
    import re
    return set(re.findall(r"protocol-watch:problem=([0-9a-f]{12})", text))


def should_attempt(args) -> int:
    """Prints yes or no: attempt a fix only when no open fix PR or issue already covers this problem, so a problem
    you have not dealt with yet gets no second PR or issue. An open fix PR with no problem marker counts as the
    same problem."""
    status = json.load(open(args.status))
    key = problem_key(status)
    reason, attempt = "", True
    pr = open_fix_pr()
    if pr:
        marks = problem_markers(thread_text(pr["number"], pr.get("body")))
        if not marks or key in marks:
            attempt, reason = False, f"fix PR #{pr['number']} for this problem is still open"
    issue = open_issue()
    if attempt and issue and key in problem_markers(thread_text(issue["number"], issue.get("body"))):
        attempt, reason = False, f"issue #{issue['number']} for this problem is still open"
        # Closing a fix PR for this problem after the issue's last update is you asking for another try.
        last = max([issue.get("updated_at") or ""] + [c.get("created_at") or "" for c in
                   gh("GET", f"/issues/{issue['number']}/comments?per_page=100") or []
                   if f"protocol-watch:problem={key}" in (c.get("body") or "")])
        for p in gh("GET", "/pulls?state=closed&per_page=30&sort=updated&direction=desc") or []:
            ref = p["head"]["ref"]
            if (ref.startswith("protocol-watch/") and not ref.startswith("protocol-watch/test-") and not p.get("merged_at")
                    and (p.get("closed_at") or "") > last and key in problem_markers(thread_text(p["number"], p.get("body")))):
                attempt, reason = True, ""
                summary(f"Fix PR #{p['number']} for this problem was closed after the issue's last update: trying again")
                break
    summary(f"Fix attempt: {'yes' if attempt else 'no, ' + reason}")
    print("yes" if attempt else "no")  # last line: the workflow reads it
    return 0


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
              f"[Workflow run]({RUN_URL})", "", f"<!-- protocol-watch:fp={fp} -->",
              f"<!-- protocol-watch:problem={problem_key(status)} -->"]
    return "\n".join(lines)


def report(args) -> int:
    status = json.load(open(args.status))
    pr_status = json.load(open(args.pr_status)) if args.pr_status and os.path.exists(args.pr_status) else None
    result = {"issue": None, "pr": None, "notes": []}
    final = dict(status)
    needs_fix = status["status"] != "green"
    left: list[dict] = []

    def set_color(color: str, headline: str) -> None:
        final["status"], final["headline"] = color, headline
        if final.get("history"):
            final["history"][-1]["status"] = color

    pr = open_fix_pr()
    if pr:
        result["pr"] = {"number": pr["number"], "url": pr["html_url"], "title": pr["title"], "branch": pr["head"]["ref"]}
        # The fix clears the problem when the check on the PR's branch finds nothing that needs a fix.
        left = problems(pr_status) if pr_status else []
        result["pr"]["findings_left"] = len(left) if pr_status else None
        # It needs a robot test when labelled so, or when it changes the app or its protocol code (anything under
        # ios/), which only a physical robot can confirm.
        labels = [l["name"] for l in pr.get("labels", [])]
        files = [f["filename"] for f in gh("GET", f"/pulls/{pr['number']}/files?per_page=100") or []]
        robot = ROBOT_LABEL in labels or any(f.startswith("ios/") for f in files)
        result["pr"]["needs_robot_test"] = robot
        # Tie the PR to the problem it was opened for, so later runs open no second PR for it.
        if needs_fix and not problem_markers(thread_text(pr["number"], pr.get("body"))):
            gh("POST", f"/issues/{pr['number']}/comments",
               {"body": "The daily protocol watch tracks this PR as the fix for the problem below. While it is open, "
                        "the watch opens no other PR or issue for the same problem.\n\n" + status.get("report_md", "") +
                        f"\n\n<!-- protocol-watch:problem={problem_key(status)} -->"})
        if needs_fix and pr_status and not left:
            if robot:
                set_color("orange", f"Fix PR #{pr['number']} needs a robot test")
            else:
                set_color("yellow", f"Fix PR #{pr['number']} is ready to merge")

    if needs_fix:
        if final["status"] not in ("yellow", "orange"):
            set_color("red", f"Fix PR #{pr['number']} does not fix it yet" if pr else "Fether needs a fix, no fix PR yet")

    outcome = os.environ.get("CLAUDE_OUTCOME", "")
    notes_path = os.environ.get("ATTEMPT_NOTES", "")
    notes = open(notes_path).read().strip() if notes_path and os.path.exists(notes_path) else ""
    issue = open_issue()
    if final["status"] in ("yellow", "orange"):
        why = (f"Fix PR #{pr['number']} clears every finding in the check on its branch and is ready to merge."
               if final["status"] == "yellow" else
               f"Fix PR #{pr['number']} clears every finding in the check on its branch, but it needs a test on a "
               f"physical robot before you merge it (it changes the app's protocol code, or is labelled `{ROBOT_LABEL}`).")
    elif pr:
        left_txt = "".join(f"\n- **{f['level']}**: {f['text']}" for f in left) if pr_status else ""
        why = (f"Fix PR #{pr['number']} is open, but it does not clear every finding: on its branch "
               f"`check.py --daily` still reports these:{left_txt or ' (the branch could not be checked)'}")
    elif os.environ.get("ATTEMPT_DECISION") == "no":
        why = ("No new fix attempt today: an open issue or fix PR already covers this problem. Close or merge it, "
               "or wait for the findings or versions to change, and the next run tries again.")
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
    pr_state = [prs.get("number"), prs.get("findings_left"), prs.get("needs_robot_test"), final["status"]] if prs else None
    fp = fingerprint(status, pr_state)

    if final["status"] == "red":
        # No fix PR clears it: open the issue, or comment on the open one when something changed.
        ensure_label()
        if not issue:
            issue = gh("POST", "/issues", {"title": f"Protocol watch: {final['headline'][:80]}",
                                           "body": issue_body(status, why, fp), "labels": [LABEL]})
            summary(f"Opened issue #{issue['number']}: {issue['html_url']}")
    if issue and final["status"] != "green":
        seen = issue.get("body") or ""
        for c in gh("GET", f"/issues/{issue['number']}/comments?per_page=100") or []:
            seen += c.get("body") or ""
        if f"protocol-watch:fp={fp}" not in seen:
            gh("POST", f"/issues/{issue['number']}/comments",
               {"body": f"Status: **{final['status']}**. The findings, versions or fix PR changed.\n\n" + issue_body(status, why, fp)})
            summary(f"Updated issue #{issue['number']}")
        result["issue"] = {"number": issue["number"], "url": issue["html_url"], "title": issue["title"]}
    elif issue and final["status"] == "green":
        gh("POST", f"/issues/{issue['number']}/comments",
           {"body": f"The daily check now passes on `main`: Fether works with the current versions.\n\n"
                    f"{status.get('report_md', '')}\n\n[Workflow run]({RUN_URL})"})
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
    a = sub.add_parser("should-attempt")
    a.add_argument("--status", required=True)
    args = ap.parse_args()
    return {"report": report, "find-pr": find_pr, "test": test, "should-attempt": should_attempt}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
