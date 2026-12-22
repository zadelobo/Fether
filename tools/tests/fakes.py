"""In-memory stand-ins for the services the tools talk to. They replace the scripts' own gh() and store lookup
functions, so urllib is never patched and nothing reaches the network."""
from __future__ import annotations

import datetime as dt
import re
from urllib.parse import parse_qs, urlsplit

REPO = "zadelobo/Fether"
BOT = "github-actions[bot]"
OWNER = "zadelobo"


def iso(minute: int) -> str:
    """Minutes after a fixed start, as GitHub writes times."""
    return (dt.datetime(2026, 12, 1) + dt.timedelta(minutes=minute)).strftime("%Y-%m-%dT%H:%M:%SZ")


class FakeGitHub:
    """The parts of the GitHub REST API the tools use, with GitHub's own pagination rules (30 a page unless
    per_page says so, 100 at most)."""

    def __init__(self, actor: str = BOT):
        self.actor = actor  # who the token belongs to: the author of everything the scripts write
        self.items: dict[int, dict] = {}  # issues and PRs share one numbering, as on GitHub
        self.comments: dict[int, list[dict]] = {}
        self.events: dict[int, list[dict]] = {}
        self.files: dict[int, list[dict]] = {}
        self.labels: dict[str, dict] = {}
        self.milestones: list[dict] = []
        self.releases: list[dict] = []
        self.tags: dict[str, str] = {}
        self.commits: dict[str, dict] = {}
        self.statuses: dict[str, list[dict]] = {}
        self.calls: list[tuple[str, str, dict | None]] = []
        self.clock = 0

    # ------------------------------------------------ building the store

    def now(self) -> str:
        self.clock += 1
        return iso(self.clock)

    def _number(self) -> int:
        return max(self.items, default=0) + 1

    def _labels(self, names) -> list[dict]:
        return [{"name": n} for n in names]

    def add_issue(self, title="An issue", body="", author=BOT, labels=(), state="open", number=None) -> dict:
        n, t = number or self._number(), self.now()
        it = {"number": n, "title": title, "body": body, "user": {"login": author}, "state": state,
              "labels": self._labels(labels), "html_url": f"https://github.com/{REPO}/issues/{n}", "milestone": None,
              "created_at": t, "updated_at": t, "closed_at": t if state == "closed" else None}
        self.items[n] = it
        self.comments.setdefault(n, [])
        return it

    def add_pr(self, branch, author=OWNER, body="", title="A PR", repo=REPO, base="main", files=("README.md",),
               labels=(), state="open", merged=False, sha=None, merge_sha=None, number=None, committed_at=None) -> dict:
        it = self.add_issue(title, body, author, labels, "closed" if merged else state, number)
        n = it["number"]
        sha = sha or f"{n:040x}"
        head_repo = {"full_name": repo} if repo else None  # None: a deleted fork
        it.update({"pull_request": {}, "html_url": f"https://github.com/{REPO}/pull/{n}",
                   "head": {"ref": branch, "sha": sha, "repo": head_repo}, "base": {"ref": base, "repo": {"full_name": REPO}},
                   "draft": False, "merged_at": self.now() if merged else None,
                   "merge_commit_sha": merge_sha or (f"{n + 0xA000:040x}" if merged else None)})
        self.files[n] = [f if isinstance(f, dict) else {"filename": f, "status": "modified"} for f in files]
        self.add_commit(sha, committed_at or it["created_at"])
        if merged:
            self.add_commit(it["merge_commit_sha"], it["merged_at"], prs=[n])
        return it

    def add_commit(self, sha, date=None, prs=()) -> None:
        date = date or self.now()
        self.commits[sha] = {"sha": sha, "commit": {"committer": {"date": date}, "author": {"date": date}}, "_prs": list(prs)}

    def add_comment(self, number, body, author=BOT) -> dict:
        c = {"id": sum(map(len, self.comments.values())) + 1, "user": {"login": author}, "body": body, "created_at": self.now()}
        self.comments.setdefault(number, []).append(c)
        return c

    def add_label_event(self, number, label, actor=OWNER, at=None, event="labeled") -> None:
        self.events.setdefault(number, []).append(
            {"event": event, "label": {"name": label}, "actor": {"login": actor}, "created_at": at or self.now()})
        have = [l for l in self.items[number]["labels"] if l["name"] != label]
        self.items[number]["labels"] = have + ([{"name": label}] if event == "labeled" else [])

    def add_release(self, version, body="", author=BOT, sha="", draft=False) -> dict:
        r = {"id": len(self.releases) + 1, "tag_name": f"v{version}", "name": f"Fether {version}", "body": body, "draft": draft,
             "prerelease": False, "author": {"login": author}, "published_at": self.now(), "target_commitish": sha,
             "html_url": f"https://github.com/{REPO}/releases/tag/v{version}"}
        self.releases.insert(0, r)
        self.tags.setdefault(f"v{version}", sha)
        return r

    def bodies(self, number) -> list[str]:
        return [c["body"] for c in self.comments.get(number, [])]

    def label_names(self, number) -> set[str]:
        return {l["name"] for l in self.items[number]["labels"]}

    def wrote(self, method=None) -> list[tuple[str, str, dict | None]]:
        return [c for c in self.calls if c[0] != "GET" and (method is None or c[0] == method)]

    # ------------------------------------------------ the API

    def gh(self, method, path, body=None):
        self.calls.append((method, path, body))
        url = urlsplit(path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}

        def missing():
            raise RuntimeError(f"{method} {path}: HTTP 404 Not Found")

        def page(rows):
            size = min(int(q.get("per_page", 30)), 100)
            start = (int(q.get("page", 1)) - 1) * size
            return [dict(r) for r in rows[start:start + size]]

        def item(n):
            return self.items.get(int(n)) or missing()

        p = url.path
        if m := re.fullmatch(r"/pulls", p):
            if method == "POST":
                if body["head"] not in {t for t in self.tags} | getattr(self, "branches", {body["head"]: ""}).keys():
                    missing()
                pr = self.add_pr(body["head"], self.actor, body.get("body", ""), body["title"], base=body["base"],
                                 sha=getattr(self, "branches", {}).get(body["head"]))
                pr["draft"] = body.get("draft", False)
                return dict(pr)
            rows = [i for i in self.items.values() if "pull_request" in i and q.get("state", "open") in (i["state"], "all")]
            rows.sort(key=lambda i: i["updated_at"] if q.get("sort") == "updated" else i["created_at"], reverse=True)
            return page(rows)
        if m := re.fullmatch(r"/pulls/(\d+)", p):
            it = item(m[1])
            if method == "PATCH":
                it.update(body)
            return dict(it)
        if m := re.fullmatch(r"/pulls/(\d+)/files", p):
            item(m[1])
            return page(self.files[int(m[1])])
        if m := re.fullmatch(r"/issues", p):
            if method == "POST":
                it = self.add_issue(body["title"], body.get("body", ""), self.actor, body.get("labels", ()))
                if body.get("milestone"):
                    it["milestone"] = {"number": body["milestone"]}
                return dict(it)
            want = set(filter(None, q.get("labels", "").split(",")))
            rows = [i for i in self.items.values() if q.get("state", "open") in (i["state"], "all")
                    and want <= {l["name"] for l in i["labels"]}]
            return page(sorted(rows, key=lambda i: i["number"], reverse=True))
        if m := re.fullmatch(r"/issues/(\d+)", p):
            it = item(m[1])
            if method == "PATCH":
                it.update({k: v for k, v in body.items() if k != "milestone"})
                if "milestone" in body:
                    it["milestone"] = {"number": body["milestone"]}
                it["updated_at"] = self.now()
            return dict(it)
        if m := re.fullmatch(r"/issues/(\d+)/comments", p):
            it = item(m[1])
            if method == "POST":
                it["updated_at"] = iso(self.clock + 1)
                return dict(self.add_comment(int(m[1]), body["body"], self.actor))
            return page(self.comments[int(m[1])])
        if m := re.fullmatch(r"/issues/(\d+)/events", p):
            item(m[1])
            return page(self.events.get(int(m[1]), []))
        if m := re.fullmatch(r"/issues/(\d+)/labels", p):
            it = item(m[1])
            it["labels"] += [{"name": l} for l in body["labels"] if l not in {x["name"] for x in it["labels"]}]
            return list(it["labels"])
        if m := re.fullmatch(r"/issues/(\d+)/labels/([^/]+)", p):
            it = item(m[1])
            if m[2] not in {l["name"] for l in it["labels"]}:
                missing()
            it["labels"] = [l for l in it["labels"] if l["name"] != m[2]]
            return it["labels"]
        if m := re.fullmatch(r"/labels", p):
            self.labels[body["name"]] = body
            return body
        if m := re.fullmatch(r"/labels/([^/]+)", p):
            return self.labels.get(m[1]) or missing()
        if p == "/milestones":
            if method == "POST":
                self.milestones.append({"number": len(self.milestones) + 1, **body})
                return self.milestones[-1]
            return page(self.milestones)
        if p == "/releases":
            if method == "POST":
                r = self.add_release(body["tag_name"][1:], body["body"], self.actor, body["target_commitish"], body.get("draft", False))
                return dict(r)
            return page(self.releases)
        if m := re.fullmatch(r"/releases/tags/(.+)", p):
            return next((dict(r) for r in self.releases if r["tag_name"] == m[1] and not r["draft"]), None) or missing()
        if m := re.fullmatch(r"/releases/(\d+)", p):
            r = next((r for r in self.releases if r["id"] == int(m[1])), None) or missing()
            r.update(body or {})
            return dict(r)
        if m := re.fullmatch(r"/git/ref/tags/(.+)", p):
            return {"object": {"sha": self.tags[m[1]], "type": "commit"}} if m[1] in self.tags else missing()
        if m := re.fullmatch(r"/commits/([0-9a-f]+)", p):
            c = self.commits.get(m[1]) or missing()
            return {k: v for k, v in c.items() if k != "_prs"}
        if m := re.fullmatch(r"/commits/([0-9a-f]+)/pulls", p):
            return page([self.items[n] for n in (self.commits.get(m[1]) or missing())["_prs"]])
        if m := re.fullmatch(r"/commits/([0-9a-f]+)/statuses", p):
            return page(self.statuses.get(m[1], []))
        if m := re.fullmatch(r"/statuses/([0-9a-f]+)", p):
            s = {**body, "creator": {"login": self.actor}, "created_at": self.now()}
            self.statuses.setdefault(m[1], []).insert(0, s)  # newest first
            return s
        raise AssertionError(f"the fake GitHub has no {method} {path}")


class FakeStore:
    """Apple's public lookup: the version teams can download, or none, or an outage."""

    def __init__(self, version: str | None = "1.0.0", fail: bool = False):
        self.version, self.fail = version, fail

    def lookup(self) -> dict | None:
        if self.fail:
            raise OSError("no route to host")
        return {"version": self.version, "currentVersionReleaseDate": iso(0)} if self.version else None
