#!/usr/bin/env python3
"""GitHub side of the release workflow (.github/workflows/release.yml): which merge ships, and the
protocol-watch issues that stay open until the fix is live on the App Store.

  gate --sha SHA       For a push to main: the merged protocol-watch/fix-* PR it came from, whether that PR
                       changed the app (anything under ios/), and the issues it references. Writes
                       pr=, app=, issues= lines for $GITHUB_OUTPUT. Prints nothing when it is not such a merge
  hold --pr N --issues "12 14" --version 1.0.1
                       Reopen those issues if the merge closed them, label them awaiting-release and say which
                       version carries the fix
  resolve --pr N --issues "12 14"
                       Close them: the PR fixed them without changing the app, so there is nothing to ship
  publish --pr N --issues "12 14" --version 1.0.1 --sha SHA
                       Publish the GitHub release v1.0.1 ("Fether 1.0.1") on the merge commit, as v1.0.0 was.
                       Does nothing if it exists (a re-run)
  pending              waiting=yes when an issue is awaiting-release or the newest release is not marked live yet
  live --version 1.0.1 [--review-version 1.0.2 --review-state REJECTED]
                       Close every awaiting-release issue whose version is at or below the version the App Store
                       serves; comment once on those whose version App Review rejected. Marks the release
                       of the live version as live on the App Store
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request

REPO = os.environ.get("GITHUB_REPOSITORY", "zadelobo/Fether")
API = f"https://api.github.com/repos/{REPO}"
WATCH = "protocol-watch"
AWAITING = "awaiting-release"
FIX_PREFIX = "protocol-watch/fix-"
REFS = re.compile(r"(?i)\b(?:fix(?:e[sd])?|close[sd]?|resolve[sd]?|refs?)\s*:?\s+#(\d+)")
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


def vtuple(s):
    parts = [int(p) for p in s.strip().lstrip("v").split(".")]
    return tuple((parts + [0, 0, 0])[:3])


def comments(n):
    return " ".join(c.get("body") or "" for c in gh("GET", f"/issues/{n}/comments?per_page=100") or [])


def nums(text):
    return [int(x) for x in text.split()]


def gate(args):
    prs = gh("GET", f"/commits/{args.sha}/pulls") or []
    pr = next((p for p in prs if p.get("merged_at") and p["head"]["ref"].startswith(FIX_PREFIX)
               and p["base"]["ref"] == "main"), None)
    if not pr:
        return
    files, page = [], 1
    while True:
        got = gh("GET", f"/pulls/{pr['number']}/files?per_page=100&page={page}") or []
        files += [f["filename"] for f in got]
        if len(got) < 100:
            break
        page += 1
    issues = []
    for n in dict.fromkeys(int(x) for x in REFS.findall(pr.get("body") or "")):
        it = gh("GET", f"/issues/{n}")
        if "pull_request" not in it and WATCH in {l["name"] for l in it.get("labels", [])}:
            issues.append(n)
    print(f"pr={pr['number']}")
    print(f"app={'yes' if any(f.startswith('ios/') for f in files) else 'no'}")
    print(f"issues={' '.join(map(str, issues))}")


def ensure_label():
    try:
        gh("GET", f"/labels/{AWAITING}")
    except RuntimeError:
        gh("POST", "/labels", {"name": AWAITING, "color": "1d76db",
                               "description": "Fixed on main; closes when the fix is live on the App Store"})


def hold(args):
    ensure_label()
    for n in nums(args.issues):
        it = gh("GET", f"/issues/{n}")
        if it["state"] == "closed":
            gh("PATCH", f"/issues/{n}", {"state": "open"})
        gh("POST", f"/issues/{n}/labels", {"labels": [AWAITING]})
        gh("POST", f"/issues/{n}/comments", {"body":
           f"**Fix merged in #{args.pr}, shipping in Fether {args.version}.** It is on its way to App Review and "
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


def store_block(text):
    return f"<!-- release:store -->\n{text}\n<!-- /release:store -->"


def publish(args):
    tag = f"v{args.version}"
    try:
        gh("GET", f"/releases/tags/{tag}")
        print(f"Release {tag} exists")
        return
    except RuntimeError:
        pass
    pr = gh("GET", f"/pulls/{args.pr}")
    prev = next((r["tag_name"] for r in gh("GET", "/releases?per_page=30") or []
                 if not r["draft"] and r["tag_name"].startswith("v")), "")
    tracked = ", ".join(f"#{n}" for n in nums(args.issues))
    lines = [f"A protocol watch fix: Fether keeps working with the latest FIRST Driver Station and Systemcore releases.",
             "", "## What changed", "", f"- {pr['title']} (#{pr['number']})"]
    if tracked:
        lines.append(f"- Fixes the protocol watch findings in {tracked}")
    lines += ["", "## Install", "",
              store_block(f"Fether {args.version} is submitted to App Review and is released on the "
                          f"[App Store]({STORE}) as soon as Apple approves it."),
              "", "To build it from source instead, see "
              "[Getting started](https://github.com/zadelobo/Fether#getting-started)."]
    if prev:
        lines += ["", f"**Full Changelog**: https://github.com/{REPO}/compare/{prev}...{tag}"]
    gh("POST", "/releases", {"tag_name": tag, "target_commitish": args.sha, "name": f"Fether {args.version}",
                             "body": "\n".join(lines), "draft": False, "prerelease": False, "make_latest": "true"})
    print(f"Published release {tag} on {args.sha[:7]}")


def mark_live(version):
    try:
        rel = gh("GET", f"/releases/tags/v{version}")
    except RuntimeError:
        return
    body = rel.get("body") or ""
    done = store_block(f"Fether {version} is live on the [App Store]({STORE}).")
    if STORE_MARK.search(body) and done not in body:
        gh("PATCH", f"/releases/{rel['id']}", {"body": STORE_MARK.sub(lambda _: done, body)})
        print(f"Release v{version}: marked live")


def waiting():
    """Whether anything waits on the App Store: an awaiting-release issue, or a release not yet marked live."""
    if [it for it in gh("GET", f"/issues?state=open&labels={AWAITING}&per_page=100") or [] if "pull_request" not in it]:
        return True
    rel = next((r for r in gh("GET", "/releases?per_page=5") or [] if not r["draft"]), None)
    return bool(rel and "<!-- release:store -->" in (rel.get("body") or "") and "is live on the" not in rel["body"])


def pending(_args):
    print(f"waiting={'yes' if waiting() else 'no'}")


def live(args):
    if not args.version.strip():
        print("The App Store does not serve Fether yet: nothing is live, nothing to close")
        return
    mark_live(args.version)
    issues = gh("GET", f"/issues?state=open&labels={AWAITING}&per_page=100") or []
    live_v = vtuple(args.version)
    for it in issues:
        if "pull_request" in it:
            continue
        n, text = it["number"], comments(it["number"])
        wanted = [vtuple(v) for v in re.findall(r"release:awaiting=([0-9.]+)", text)]
        if not wanted:
            continue
        need = max(wanted)
        need_s = ".".join(map(str, need))
        if live_v >= need:
            gh("POST", f"/issues/{n}/comments", {"body":
               f"**Live on the App Store**: Fether {args.version} carries the fix and is what the "
               f"[App Store]({STORE}) serves now. Teams get it with their next update.\n\n[Workflow run]({RUN_URL})"})
            gh("PATCH", f"/issues/{n}", {"state": "closed", "state_reason": "completed"})
            try:
                gh("DELETE", f"/issues/{n}/labels/{AWAITING}")
            except RuntimeError:
                pass
            print(f"#{n}: closed, {args.version} is live")
        elif (args.review_state in ("REJECTED", "METADATA_REJECTED", "INVALID_BINARY")
              and args.review_version and vtuple(args.review_version) == need
              and f"release:rejected={need_s}" not in text):
            gh("POST", f"/issues/{n}/comments", {"body":
               f"**App Review did not approve Fether {need_s}** ({args.review_state}). The fix is on main but not "
               f"on the App Store. Read Apple's message in App Store Connect, resolve it, and resubmit there; this "
               f"issue closes when {need_s} or later is live.\n\n<!-- release:rejected={need_s} -->\n\n"
               f"[Workflow run]({RUN_URL})"})
            print(f"#{n}: {need_s} rejected, commented")
        else:
            print(f"#{n}: waiting for {need_s}, App Store serves {args.version}")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("gate"); g.add_argument("--sha", required=True)
    h = sub.add_parser("hold"); h.add_argument("--pr", required=True); h.add_argument("--issues", default=""); h.add_argument("--version", required=True)
    pb = sub.add_parser("publish"); pb.add_argument("--pr", required=True); pb.add_argument("--issues", default="")
    pb.add_argument("--version", required=True); pb.add_argument("--sha", required=True)
    r = sub.add_parser("resolve"); r.add_argument("--pr", required=True); r.add_argument("--issues", default="")
    sub.add_parser("pending")
    l = sub.add_parser("live"); l.add_argument("--version", required=True)
    l.add_argument("--review-version", default=""); l.add_argument("--review-state", default="")
    a = p.parse_args(argv)
    {"gate": gate, "hold": hold, "publish": publish, "resolve": resolve, "live": live, "pending": pending}[a.cmd](a)


if __name__ == "__main__":
    main()
