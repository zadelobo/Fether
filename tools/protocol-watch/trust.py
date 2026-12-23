"""What the protocol watch and the release workflow believe on a public repository, where anyone can open a PR or an
issue, comment, and name a branch. Shared by github_report.py and ../release/issues.py.

Both keep their state in GitHub itself, as hidden markers such as <!-- protocol-watch:finding=... --> and
<!-- release:awaiting=1.0.1 -->. A marker counts only when someone on ALLOWLIST wrote it, a PR is a fix PR only when
is_fix_pr says so, and text that comes from anywhere else goes through defang() before one of our bots repeats it,
because a marker in a bot's own comment would count.
"""
from __future__ import annotations

import os
import re
from typing import Callable, Iterator

HOME = "zadelobo/Fether"
OWNER = "zadelobo"  # the only person whose robot-tested label counts
FIX_PREFIX = "protocol-watch/fix-"


def _app_bot() -> set[str]:
    """The GitHub App that opens fix PRs, from the repository variable FETHER_BOT_LOGIN, which only an admin can set.
    It is not a constant here because until the App exists, anyone could register one under a name written down."""
    login = os.environ.get("FETHER_BOT_LOGIN", "").strip().lower()
    return {login} if re.fullmatch(r"[a-z0-9][a-z0-9-]*\[bot\]", login) else set()


# The only accounts whose PRs, issues, comments, labels and statuses steer the pipeline.
ALLOWLIST = frozenset({"zadelobo", "claude[bot]", "github-actions[bot]"} | _app_bot())

# A PR that changes these judges or ships itself, so a person must review it: it can never be yellow or orange.
CHECKER_PATHS = ("tools/", ".github/")
# GitHub lists at most this many files of a PR. A longer PR cannot be read fully, so it counts as changing the checker.
MAX_PR_FILES = 3000

Gh = Callable[..., object]


def allowed(user: dict | None) -> bool:
    return bool(user) and (user.get("login") or "").lower() in ALLOWLIST


def pages(gh: Gh, path: str, size: int = 100) -> Iterator[dict]:
    """Every row of a GitHub list, page after page. Stops early when the caller does."""
    sep, n = "&" if "?" in path else "?", 1
    while True:
        rows = gh("GET", f"{path}{sep}per_page={size}&page={n}") or []
        yield from rows
        if len(rows) < size:
            return
        n += 1


def is_fix_pr(pr: dict) -> bool:
    """A fix PR of the watch: our own repository, the fix branch prefix, and an allowlisted author."""
    head, base = pr.get("head") or {}, pr.get("base") or {}
    return ((head.get("repo") or {}).get("full_name", "").lower() == HOME.lower()
            and (head.get("ref") or "").startswith(FIX_PREFIX) and base.get("ref") == "main" and allowed(pr.get("user")))


def changed_paths(gh: Gh, number: int) -> list[str]:
    """Every path a PR touches, both names of a renamed file."""
    out = []
    for f in pages(gh, f"/pulls/{number}/files"):
        out += [f["filename"]] + ([f["previous_filename"]] if f.get("previous_filename") else [])
    return out


def changes_checker(paths: list[str]) -> bool:
    return len(paths) >= MAX_PR_FILES or any(p.startswith(CHECKER_PATHS) for p in paths)


def changes_app(paths: list[str]) -> bool:
    return any(p.startswith("ios/") for p in paths)


def trusted_text(gh: Gh, item: dict) -> str:
    """An issue's or PR's body and comments, only the parts that allowlisted authors wrote."""
    text = [item.get("body") or ""] if allowed(item.get("user")) else []
    text += [c.get("body") or "" for c in pages(gh, f"/issues/{item['number']}/comments") if allowed(c.get("user"))]
    return "\n".join(text)


def markers(text: str, kind: str, value: str = r"[0-9a-f]+") -> list[str]:
    """The values of <!-- kind=value --> markers in text, oldest first. kind is such as protocol-watch:finding."""
    return re.findall(rf"<!--\s*{re.escape(kind)}=({value})\s*-->", text)


def defang(text: str, keep_refs: bool = False) -> str:
    """Text from upstream, the fixing agent or a PR title, made safe to repeat in our own comments: no hidden
    markers, no @mentions, and no #12 that GitHub or issues.py would read as a reference (unless keep_refs)."""
    text = re.sub(r"<!--", "&lt;!--", text or "")
    text = re.sub(r"@(?=\w)", "@\u200b", text)
    return text if keep_refs else re.sub(r"#(?=\d)", "#\u200b", text)


# ---------------------------------------------------------------- the release's progress

# release.yml records each step of a release as a commit status on the commit it ships. Anyone can read it, only a
# token of this repository can write it, and it stays when a run fails, so a re-run and the daily report can both use
# it. See ../release/README.md.
RELEASE_CONTEXT = "release/app-store"
# App Store Connect states in which App Review has turned a version down.
REJECTED = ("REJECTED", "METADATA_REJECTED", "INVALID_BINARY")
REFS = re.compile(r"(?i)\b(?:fix(?:e[sd])?|close[sd]?|resolve[sd]?|refs?)\s*:?\s+#(\d+)")


def referenced_issues(pr: dict) -> list[int]:
    return list(dict.fromkeys(int(x) for x in REFS.findall(pr.get("body") or "")))


def release_state(gh: Gh, sha: str | None) -> dict | None:
    """The newest recorded step for a commit: state (pending, success or failure), version, build, step, detail.
    None without a record, or without a commit: GitHub can lose a merged PR's after a rewrite of the history."""
    if not sha:
        return None
    for s in pages(gh, f"/commits/{sha}/statuses"):  # newest first
        if s.get("context") == RELEASE_CONTEXT and allowed(s.get("creator")):
            fields, _, detail = (s.get("description") or "").partition(" | ")
            got = dict(re.findall(r"(version|build|step)=([\w.-]+)", fields))
            return {"state": s["state"], "version": got.get("version"), "build": got.get("build"), "step": got.get("step"),
                    "detail": detail, "at": s.get("created_at")}
    return None


def record_release(gh: Gh, sha: str, state: str, version: str = "", build: str = "", step: str = "", detail: str = "", url: str = "") -> None:
    fields = " ".join(f"{k}={v}" for k, v in (("version", version), ("build", build), ("step", step)) if v)
    text = f"{fields} | {detail}" if detail else fields
    gh("POST", f"/statuses/{sha}", {"state": state, "context": RELEASE_CONTEXT, "description": text[:140], "target_url": url})
