#!/usr/bin/env python3
"""GitHub side of the release workflow (.github/workflows/release.yml): which commit ships, how far its release got,
the GitHub release, and the protocol-watch issues that stay open until the fix is live on the App Store.

  gate --sha SHA       For a push to main: the merged protocol-watch/fix-* PR it came from, whether it changes the app
                       (anything under ios/), and the issues it references. Writes pr=, app=, issues= and release=
                       for $GITHUB_OUTPUT, or nothing when it is not such a merge. Fails when the PR needs a robot
                       test and does not carry one (see robot_test_missing)
  gate-manual --sha SHA --dry-run true|false --override-reason TEXT
                       The same gate for a release run by hand, for everything on main since the last release
  state --sha SHA      The version, build and step an earlier run recorded for this commit
  record --sha SHA --version V --build B --step STEP [--done]
                       Records a finished step as a commit status (../protocol-watch/trust.py)
  fail --sha SHA       Records that the release stopped, after the last recorded step
  changes --sha SHA --body FILE
                       Every commit since the previous release: a list for the GitHub release and the job summary
  notes-input --sha SHA --out DIR
                       What Claude reads to write What's New (WHATS_NEW.md): commits.md and app.diff
  notes --out FILE     What's New for the App Store, from Claude's answer in $NOTES. Checks it, lays it out as plain
                       text and shows it in the job summary. Falls back to a fixed line
  publish --version V --sha SHA [--pr N --issues "12 14"] --changes FILE [--override-reason TEXT]
                       Tags the commit and publishes the GitHub release. Does nothing if it exists (a re-run)
  hold --pr N --issues "12 14" --version 1.0.1
                       Reopen those issues if the merge closed them, label them awaiting-release and say once which
                       version carries the fix
  resolve --pr N --issues "12 14"
                       Close them: the PR fixed them without changing the app, so there is nothing to ship
  pending              waiting=yes when an issue is awaiting-release or the newest release is not marked live yet
  live --version 1.0.1 [--review-version 1.0.2 --review-state REJECTED]
                       Close every awaiting-release issue whose version is at or below the version the App Store
                       serves; comment once on those whose version App Review rejected. Keeps App Review's state on
                       the GitHub release, and marks the release of the live version as live on the App Store
"""
import argparse
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "protocol-watch"))
import trust  # noqa: E402

REPO = os.environ.get("GITHUB_REPOSITORY", "zadelobo/Fether")
API = f"https://api.github.com/repos/{REPO}"
WATCH = "protocol-watch"
AWAITING = "awaiting-release"
ROBOT_TESTED, NEEDS_ROBOT = "robot-tested", "needs-robot-test"
WHATS_NEW = "Keeps Fether working with the latest FIRST Driver Station and Systemcore releases."
STORE = "https://apps.apple.com/app/fether-robot-control/id6848372530"
RUN_URL = (f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{REPO}/actions/runs/"
           f"{os.environ.get('GITHUB_RUN_ID', '')}")


def gh(method, path, body=None):
    req = urllib.request.Request(
        path if path.startswith("http") else API + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}", "Accept": "application/vnd.github+json",
                 "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "fether-release"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            data = r.read()
            return json.loads(data) if data else None
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:300]}") from None


def find(path):
    """GET, or None when GitHub has no such thing. Any other failure is raised: it does not mean "missing"."""
    try:
        return gh("GET", path)
    except RuntimeError as e:
        if "HTTP 404" in str(e):
            return None
        raise


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def summary(text):
    print(text, file=sys.stderr)  # stdout is for $GITHUB_OUTPUT
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(text + "\n\n")


def vtuple(s):
    parts = [int(p) for p in s.strip().lstrip("v").split(".")]
    return tuple((parts + [0, 0, 0])[:3])


def gh_list(path):
    return trust.pages(gh, path)


def awaited(issue):
    """The versions an issue waits for, and what allowlisted authors wrote on it."""
    text = trust.trusted_text(gh, issue)
    return [vtuple(v) for v in trust.markers(text, "release:awaiting", r"[0-9.]+")], text


def awaiting_issues():
    return [it for it in gh_list(f"/issues?state=open&labels={AWAITING}") if "pull_request" not in it]


def nums(text):
    return [int(x) for x in text.split()]


# ---------------------------------------------------------------- the gate

def robot_test_missing(pr):
    """Why this PR may not ship, or None when it may: a PR that changes the app, or is labelled needs-robot-test, ships
    only with a robot-tested label that the owner added after the PR's last commit."""
    n = pr["number"]
    labels = {l["name"] for l in gh("GET", f"/pulls/{n}").get("labels", [])}  # as they are now, not at the merge
    if NEEDS_ROBOT not in labels and not trust.changes_app(trust.changed_paths(gh, n)):
        return None
    if ROBOT_TESTED not in labels:
        return f"it has no `{ROBOT_TESTED}` label"
    # The committer date can be set by whoever commits, so the times GitHub itself saw a force-push count too.
    changed = [gh("GET", f"/commits/{pr['head']['sha']}")["commit"]["committer"]["date"]]
    last = None
    for e in gh_list(f"/issues/{n}/events"):  # oldest first
        if e["event"] == "head_ref_force_pushed":
            changed.append(e["created_at"])
        elif e["event"] in ("labeled", "unlabeled") and (e.get("label") or {}).get("name") == ROBOT_TESTED:
            last = e
    if not last or last["event"] != "labeled" or ((last.get("actor") or {}).get("login") or "").lower() != trust.OWNER:
        return f"its `{ROBOT_TESTED}` label was not added by {trust.OWNER}"
    if last["created_at"] <= max(changed):
        return f"its `{ROBOT_TESTED}` label is older than its last commit"
    return None


REFUSED = "<!-- release:refused -->"


def refuse(pr, why):
    """Says so on the PR, once, and leaves its issues alone."""
    n = pr["number"]
    ensure_label(ROBOT_TESTED, "0e8a16", "The owner drove a robot with this change")
    if REFUSED not in trust.trusted_text(gh, {"number": n}):
        gh("POST", f"/issues/{n}/comments", {"body":
           f"**Not released: {why}.** This PR changes the app or is labelled `{NEEDS_ROBOT}`, so it ships only after a "
           f"test on a physical robot. Test it, then have @{trust.OWNER} add the label `{ROBOT_TESTED}` here (remove it "
           f"first if it is already on) and re-run the failed jobs of the [release run]({RUN_URL}).\n\n{REFUSED}"})
    print(f"::error::PR #{n} is not released: {why}", file=sys.stderr)


def out(**values):
    for k, v in values.items():
        print(f"{k}={v}")


def gate(args):
    pr = next((p for p in gh_list(f"/commits/{args.sha}/pulls") if p.get("merged_at") and trust.is_fix_pr(p)), None)
    if not pr:
        return 0
    app = trust.changes_app(trust.changed_paths(gh, pr["number"]))
    recorded = trust.release_state(gh, args.sha)
    # A re-run keeps what an earlier run recorded: the release picks up from there.
    fresh = not (recorded and recorded["version"])
    if why := robot_test_missing(pr):
        refuse(pr, why)
        if fresh:
            trust.record_release(gh, args.sha, "failure", step="gate", detail=f"needs a robot test: {why}".replace("`", ""), url=RUN_URL)
        return 1
    issues = []
    for n in trust.referenced_issues(pr):
        it = find(f"/issues/{n}")
        if it and "pull_request" not in it and WATCH in {l["name"] for l in it.get("labels", [])}:
            issues.append(n)
    if app and fresh:
        trust.record_release(gh, args.sha, "pending", step="gate", detail="waiting for the release job", url=RUN_URL)
    out(pr=pr["number"], app="yes" if app else "no", issues=" ".join(map(str, issues)), release="yes" if app else "no")
    return 0


def gate_manual(args):
    if args.dry_run == "true":
        out(release="yes")  # builds and signs, ships nothing
        return 0
    if os.environ.get("GITHUB_REF") != "refs/heads/main":
        print("::error::a full release ships main: run the workflow on main", file=sys.stderr)
        return 1
    if reason := args.override_reason.strip():
        summary(f"**The robot-test gate was overridden** by {os.environ.get('GITHUB_ACTOR', 'the person who ran this')}: "
                f"{trust.defang(reason)}")
        out(release="yes")
        return 0
    refused, seen = 0, set()
    for sha, subject in commits_since(previous_tag(args.sha), args.sha):
        prs = [p for p in gh_list(f"/commits/{sha}/pulls") if p.get("merged_at") and p["base"]["ref"] == "main"]
        for pr in prs:
            if pr["number"] not in seen:
                seen.add(pr["number"])
                if why := robot_test_missing(pr):
                    refuse(pr, why)
                    refused += 1
        if not prs and trust.changes_app(files_of(sha)):
            print(f"::error::commit {sha[:7]} ({trust.defang(subject)}) changes the app without a PR, so nothing says it "
                  "was tested on a robot", file=sys.stderr)
            refused += 1
    if refused:
        print("::error::to ship anyway, run the workflow again with an override_reason", file=sys.stderr)
        return 1
    out(release="yes")
    return 0


# ---------------------------------------------------------------- progress

def state(args):
    """Fails when a newer release already carries this commit: re-running the old one would replace a newer build."""
    here = [t for t in git("tag", "--points-at", args.sha, "-l", "v*").splitlines()]
    newer = [t for t in git("tag", "--contains", args.sha, "-l", "v*").splitlines() if t not in here]
    if newer:
        sys.exit(f"::error::{max(newer, key=vtuple)} already carries this commit: nothing to release")
    got = trust.release_state(gh, args.sha) or {}
    # A tag with no recorded step was made by hand, or by the workflow before it recorded steps.
    version = got.get("version") or (max(here, key=vtuple)[1:] if here else "")
    out(version=version, build=got.get("build") or "", step=got.get("step") or "")


def record(args):
    trust.record_release(gh, args.sha, "success" if args.done else "pending", args.version, args.build, args.step, url=RUN_URL)


def fail(args):
    got = trust.release_state(gh, args.sha) or {}
    step = got.get("step") or "none"
    trust.record_release(gh, args.sha, "failure", got.get("version") or "", got.get("build") or "", step,
                         f"stopped after the step {step}; re-run the failed jobs", RUN_URL)


# ---------------------------------------------------------------- what ships

def previous_tag(sha):
    """The newest release before this commit, not one on it (a re-run)."""
    here = set(git("tag", "--points-at", sha, "-l", "v*").splitlines())
    tags = [t for t in git("tag", "--merged", sha, "-l", "v*").splitlines() if t not in here and re.fullmatch(r"v\d+(\.\d+){1,2}", t)]
    return max(tags, key=vtuple, default="")


def commits_since(tag, sha):
    """(sha, subject) of every commit a release adds, newest first."""
    rows = git("log", "--format=%H%x09%s", f"{tag}..{sha}" if tag else sha).splitlines()
    return [tuple(r.split("\t", 1)) for r in rows]


def files_of(sha):
    return git("diff-tree", "--root", "--no-commit-id", "--name-only", "-r", "-m", "--first-parent", sha).splitlines()


def notes_input(args):
    """What Claude reads to write What's New: the net change to the app, and the messages of the commits behind it."""
    tag = previous_tag(args.sha)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    app = [sha for sha, _ in commits_since(tag, args.sha) if trust.changes_app(files_of(sha))]
    messages = [git("show", "-s", "--format=%s%n%n%b", sha) for sha in app]
    (out / "commits.md").write_text("\n\n---\n\n".join(messages) + "\n")
    base = tag or git("hash-object", "-t", "tree", "/dev/null")
    (out / "app.diff").write_text(git("diff", "--no-ext-diff", "--no-textconv", base, args.sha, "--", "ios",
                                      ":(exclude,glob)ios/**/Tests/**") + "\n")
    print(f"{len(app)} commits change the app since {tag or 'the start'}")


def plain(text):
    """One line of plain text. App Store Connect refuses angle brackets and emoji, and shows Markdown as typed."""
    text = "".join(c if c.isprintable() else " " for c in str(text))
    text = re.sub(r"\s+>\s+", ", ", text)  # a menu path: Settings > About
    text = "".join(c for c in text if ord(c) < 0x2190 and c not in "<>`*")
    return " ".join(text.split()).lstrip("-# ").strip()


def render_notes(raw):
    """What's New from Claude's structured answer. Raises ValueError when it is not fit to publish."""
    data = json.loads(raw)
    sections = data.get("sections") if isinstance(data, dict) else None
    if not isinstance(sections, list) or not 1 <= len(sections) <= 4:
        raise ValueError("it needs one to four sections")
    blocks = []
    for section in sections:
        if not isinstance(section, dict) or not isinstance(section.get("items"), list):
            raise ValueError("a section is not a title with a list of items")
        title, items = plain(section.get("title", "")), [plain(i) for i in section["items"]]
        if not title or not items or not all(items):
            raise ValueError("a title or an item is empty")
        if len(title) > 70 or len(items) > 6 or max(map(len, items)) > 250:
            raise ValueError("a title, an item or a list is too long")
        blocks.append("\n".join([title, *(f"- {i}" for i in items)]))
    text = "\n\n".join(blocks)
    if len(text) > 4000:
        raise ValueError("it is longer than the App Store allows")
    internal = re.search(r"https?://|www\.|#\d|\bclaude\b|\bpull request\b|\bprotocol watch\b", text, re.I)
    if internal:
        raise ValueError(f"it mentions {internal[0]!r}")
    return text


def notes(args):
    """Never fails the release: without a usable text it takes the fixed line, and says so where you approve."""
    try:
        text, problem = render_notes(os.environ.get("NOTES", "")), ""
    except ValueError as e:  # JSONDecodeError is one
        text, problem = WHATS_NEW, " ".join(str(e).split())
    Path(args.out).write_text(text + "\n")
    head = "### What's New on the App Store\n\nRead this before you approve. It is published as shown.\n\n"
    if problem:
        print(f"::warning::Claude wrote no usable What's New ({problem}). The fixed line is used")
        head += ("**Claude wrote no usable text, so this is the fixed line.** For another try, reject the approval and "
                 "re-run the job `notes`.\n\n")
    summary(f"{head}```text\n{text}\n```")


def changes(args):
    tag = previous_tag(args.sha)
    rows = commits_since(tag, args.sha)
    app = [sha for sha, _ in rows if trust.changes_app(files_of(sha))]
    lines = [f"Every commit since {tag or 'the start'}. **App** marks the ones that change the app.", ""]
    lines += [f"- {sha[:7]} {'**App** ' if sha in app else ''}{trust.defang(subject, keep_refs=True)}" for sha, subject in rows]
    text = "\n".join(lines)
    with open(args.body, "w") as f:
        f.write(text[:60000] + "\n")
    summary("### What this release ships\n\n" + text[:60000])


def ensure_label(name=AWAITING, color="1d76db", desc="Fixed on main; closes when the fix is live on the App Store"):
    if not find(f"/labels/{name}"):
        gh("POST", "/labels", {"name": name, "color": color, "description": desc})


def hold(args):
    ensure_label()
    for n in nums(args.issues):
        it = gh("GET", f"/issues/{n}")
        if it["state"] == "closed":
            gh("PATCH", f"/issues/{n}", {"state": "open"})
        gh("POST", f"/issues/{n}/labels", {"labels": [AWAITING]})
        if vtuple(args.version) in awaited(it)[0]:
            print(f"#{n}: already awaiting release {args.version}")
            continue
        gh("POST", f"/issues/{n}/comments", {"body":
           f"**Fix merged in #{args.pr}, shipping in Fether {args.version}.** It is submitted to App Review and "
           f"is released as soon as Apple approves it. This issue closes when {args.version} is live on the "
           f"[App Store]({STORE}).\n\n<!-- release:awaiting={args.version} -->\n\n[Workflow run]({RUN_URL})"})
        print(f"#{n}: awaiting release {args.version}")


def resolve(args):
    for n in nums(args.issues):
        it = gh("GET", f"/issues/{n}")
        if it["state"] == "open":
            gh("POST", f"/issues/{n}/comments", {"body":
               f"**Fixed in #{args.pr}.** The fix does not change the app, so there is no App Store release to wait for."})
            gh("PATCH", f"/issues/{n}", {"state": "closed", "state_reason": "completed"})
        print(f"#{n}: closed")


STORE_MARK = re.compile(r"<!-- release:store -->.*?<!-- /release:store -->", re.S)


def submitted_text(version):
    return (f"Fether {version} is submitted to App Review and is released on the [App Store]({STORE}) as soon as "
            f"Apple approves it.")


def store_block(text):
    return f"<!-- release:store -->\n{text}\n<!-- /release:store -->"


def publish(args):
    tag = f"v{args.version}"
    if find(f"/releases/tags/{tag}"):
        print(f"Release {tag} exists")
        return
    ref = find(f"/git/ref/tags/{tag}")
    if ref and ref["object"]["type"] == "commit" and ref["object"]["sha"] != args.sha:
        sys.exit(f"::error::the tag {tag} is on another commit, {ref['object']['sha'][:7]}")
    prev = previous_tag(args.sha)
    lines = []
    if args.pr:
        pr = gh("GET", f"/pulls/{args.pr}")
        tracked = ", ".join(f"#{n}" for n in nums(args.issues))
        lines += ["A protocol watch fix: Fether keeps working with the latest FIRST Driver Station and Systemcore releases.",
                  "", "## The fix", "", f"- {trust.defang(pr['title'])} (#{pr['number']})"]
        if tracked:
            lines.append(f"- Fixes the protocol watch findings in {tracked}")
        lines.append("")
    if args.override_reason.strip():
        lines += [f"**Released without the robot-test gate.** Reason: {trust.defang(args.override_reason.strip())}", ""]
    lines += ["## What changed", "", open(args.changes).read().strip(), "", "## Install", "",
              store_block(submitted_text(args.version)),
              "", "To build it from source instead, see "
              "[Getting started](https://github.com/zadelobo/Fether#getting-started)."]
    if prev:
        lines += ["", f"**Full Changelog**: https://github.com/{REPO}/compare/{prev}...{tag}"]
    gh("POST", "/releases", {"tag_name": tag, "target_commitish": args.sha, "name": f"Fether {args.version}",
                             "body": "\n".join(lines), "draft": False, "prerelease": False, "make_latest": "true"})
    print(f"Published release {tag} on {args.sha[:7]}")


def set_store_block(version, text):
    """The release's text from before, when this changed it."""
    rel = find(f"/releases/tags/v{version}")
    if not rel:
        return None
    body, block = rel.get("body") or "", store_block(text)
    if trust.allowed(rel.get("author")) and STORE_MARK.search(body) and block not in body and "is live on the" not in body:
        gh("PATCH", f"/releases/{rel['id']}", {"body": STORE_MARK.sub(lambda _: block, body)})
        print(f"Release v{version}: {text.splitlines()[0]}")
        return body
    return None


def mark_live(version):
    return set_store_block(version, f"Fether {version} is live on the [App Store]({STORE}).") is not None


def mark_review(version, state):
    """Keeps App Review's word on the release itself, where the daily status reads it: a rejection turns the status
    to attention, and a resubmission turns it back. True when it did either: moving from one state of a normal review
    to the next changes no color."""
    if not re.fullmatch(r"[A-Z_]+", state or ""):
        return False
    text = (f"App Review did not approve Fether {version} ({state}). The fix is not on the App Store yet."
            if state in trust.REJECTED else submitted_text(version))
    before = set_store_block(version, f"{text}\n<!-- release:review={state} -->")
    if before is None:
        return False
    was = (trust.markers(before, "release:review", r"\w+") or [""])[-1]
    return (was in trust.REJECTED) != (state in trust.REJECTED)


def waiting():
    """Whether anything waits on the App Store: an awaiting-release issue, or a release not yet marked live."""
    if awaiting_issues():
        return True
    rel = next((r for r in gh_list("/releases") if not r["draft"] and trust.allowed(r.get("author"))), None)
    return bool(rel and "<!-- release:store -->" in (rel.get("body") or "") and "is live on the" not in rel["body"])


def pending(_args):
    print(f"waiting={'yes' if waiting() else 'no'}")


def live(args):
    """Prints changed=yes when the daily status would now read differently, so that the workflow starts the watch. Also
    when it stops halfway: what it did before that counts."""
    changed = []
    try:
        follow_store(args, changed)
    finally:
        out(changed="yes" if any(changed) else "no")


def follow_store(args, changed):
    # An empty version: the App Store does not serve Fether (yet). Nothing can close, but App Review can still have
    # turned the first version down, so the rejection is handled either way.
    serves = args.version.strip()
    live_v = vtuple(serves) if serves else None
    if serves:
        changed.append(mark_live(serves))
    if args.review_version and not (live_v and live_v >= vtuple(args.review_version)):
        changed.append(mark_review(args.review_version, args.review_state))
    for it in awaiting_issues():
        n = it["number"]
        wanted, text = awaited(it)
        if not wanted:
            continue
        need = max(wanted)
        need_s = ".".join(map(str, need))
        if live_v and live_v >= need:
            gh("POST", f"/issues/{n}/comments", {"body":
               f"**Live on the App Store**: Fether {args.version} carries the fix and is what the "
               f"[App Store]({STORE}) serves now. Automatic updates reach teams over up to 7 days; anyone can update from the App Store page now.\n\n[Workflow run]({RUN_URL})"})
            gh("PATCH", f"/issues/{n}", {"state": "closed", "state_reason": "completed"})
            changed.append(True)
            try:
                gh("DELETE", f"/issues/{n}/labels/{AWAITING}")
            except RuntimeError:
                pass
            print(f"#{n}: closed, {args.version} is live")
        elif (args.review_state in trust.REJECTED
              and args.review_version and vtuple(args.review_version) == need
              and need_s not in trust.markers(text, "release:rejected", r"[0-9.]+")):
            gh("POST", f"/issues/{n}/comments", {"body":
               f"**App Review did not approve Fether {need_s}** ({args.review_state}). The fix is on main but not "
               f"on the App Store. Read Apple's message in App Store Connect, resolve it, and resubmit there; this "
               f"issue closes when {need_s} or later is live.\n\n<!-- release:rejected={need_s} -->\n\n"
               f"[Workflow run]({RUN_URL})"})
            changed.append(True)
            print(f"#{n}: {need_s} rejected, commented")
        else:
            print(f"#{n}: waiting for {need_s}, App Store serves {serves or 'nothing'}")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    def cmd(name, *required, **optional):
        c = sub.add_parser(name)
        for o in required:
            c.add_argument(f"--{o}", required=True)
        for o, default in optional.items():
            c.add_argument(f"--{o.replace('_', '-')}", default=default)
        return c
    cmd("gate", "sha")
    cmd("gate-manual", "sha", dry_run="true", override_reason="")
    cmd("state", "sha")
    cmd("record", "sha", "version", "build", "step").add_argument("--done", action="store_true")
    cmd("fail", "sha")
    cmd("changes", "sha", "body")
    cmd("notes-input", "sha", "out")
    cmd("notes", "out")
    cmd("publish", "version", "sha", "changes", pr="", issues="", override_reason="")
    cmd("hold", "pr", "version", issues="")
    cmd("resolve", "pr", issues="")
    cmd("pending")
    cmd("live", "version", review_version="", review_state="")
    a = p.parse_args(argv)
    return {"gate": gate, "gate-manual": gate_manual, "state": state, "record": record, "fail": fail, "changes": changes,
            "notes-input": notes_input, "notes": notes,
            "publish": publish, "hold": hold, "resolve": resolve, "pending": pending, "live": live}[a.cmd](a) or 0


if __name__ == "__main__":
    sys.exit(main())
