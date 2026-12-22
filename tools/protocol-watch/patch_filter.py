#!/usr/bin/env python3
"""Decides whether the fixing agent's patch may be applied to main, then applies it.

    patch_filter.py --repo CHECKOUT --patch fix.patch [--notes validate.md]

The patch is untrusted. It is applied to a scratch index first, which writes no files, and git's own list of what
changed is judged: both names of a rename count, so do deletions. Only regular text files under ios/, README.md and
tools/protocol-watch/ may change, minus FORBIDDEN. Then it is applied to CHECKOUT and its index.

Prints for $GITHUB_OUTPUT: ok=yes or no, checker=yes when it touches the watch's own tools (a person must review it),
app=yes when it changes the app, and tree=, the git tree of the result, which the job that opens the PR must arrive at too.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import trust  # noqa: E402

ALLOWED_DIRS = ("ios/", "tools/protocol-watch/")
ALLOWED_FILES = ("README.md",)
# What the check compares against. Changing one of these makes a finding disappear without fixing anything.
FORBIDDEN = {"tools/protocol-watch/expected_trace.json": "it is re-recorded only after a hardware test",
             "tools/protocol-watch/expected_diffs.json": "a person adds an expected difference, after confirming it on a robot"}
REGULAR = {"100644", "100755"}
NONE = "000000"
MAX_BYTES = 1_000_000


def git(repo: Path, *args: str, env: dict | None = None, data: bytes | None = None) -> bytes:
    p = subprocess.run(["git", "-C", str(repo), "-c", "core.hooksPath=/dev/null", *args], capture_output=True, input=data,
                       env={**os.environ, **(env or {})})
    if p.returncode != 0:
        raise ValueError(p.stderr.decode(errors="replace").strip()[:500] or f"git {args[0]} failed")
    return p.stdout


def path_problem(path: str) -> str | None:
    if path in FORBIDDEN:
        return f"{path} may not change: {FORBIDDEN[path]}"
    if path in ALLOWED_FILES or path.startswith(ALLOWED_DIRS):
        return None
    return f"{path} is outside {', '.join(ALLOWED_DIRS)} and {', '.join(ALLOWED_FILES)}"


def judge(repo: Path, patch: bytes) -> tuple[list[str], list[str]]:
    """(problems, changed paths) of a patch against the checkout's HEAD, without writing to the checkout."""
    if not patch.strip():
        return ["the patch is empty"], []
    if len(patch) > MAX_BYTES:
        return [f"the patch is larger than {MAX_BYTES} bytes"], []
    with tempfile.TemporaryDirectory() as tmp:
        env = {"GIT_INDEX_FILE": str(Path(tmp) / "index")}
        git(repo, "read-tree", "HEAD", env=env)
        try:
            git(repo, "apply", "--cached", "--binary", "--whitespace=nowarn", "-", env=env, data=patch)
        except ValueError as e:  # also how git refuses ../, .git/ and paths behind a symlink
            return [f"git does not apply it: {e}"], []
        # --no-renames: a rename is a deletion and an addition, so both paths are judged.
        raw = git(repo, "diff", "--cached", "--raw", "-z", "--no-renames", "HEAD", env=env).decode(errors="surrogateescape").split("\0")
        numstat = git(repo, "diff", "--cached", "--numstat", "-z", "--no-renames", "HEAD", env=env).decode(errors="surrogateescape")
    problems, paths = [], []
    for meta, path in zip(raw[0::2], raw[1::2]):
        old_mode, new_mode = meta.lstrip(":").split()[:2]
        paths.append(path)
        if why := path_problem(path):
            problems.append(why)
        if {old_mode, new_mode} - REGULAR - {NONE}:
            problems.append(f"{path} is a symlink or submodule, not a regular file")
    problems += [f"{row.split(chr(9), 2)[2]} is a binary file" for row in numstat.split("\0") if row.startswith("-\t-\t")]
    return (problems if paths else ["the patch changes nothing"]), paths


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--patch", type=Path, required=True)
    ap.add_argument("--notes", type=Path, help="write why a patch was refused here")
    args = ap.parse_args(argv)
    patch = args.patch.read_bytes()
    problems, paths = judge(args.repo, patch)
    if problems:
        text = "The patch was refused:\n\n" + "\n".join(f"- {trust.defang(ascii(p)[1:-1])}" for p in problems[:20])
        print(text, file=sys.stderr)
        if args.notes:
            args.notes.write_text(text + "\n")
        print("ok=no\nchecker=no\napp=no\ntree=")
        return 0
    git(args.repo, "apply", "--index", "--binary", "--whitespace=nowarn", "-", data=patch)
    tree = git(args.repo, "write-tree").decode().strip()
    yes = lambda b: "yes" if b else "no"
    print(f"ok=yes\nchecker={yes(trust.changes_checker(paths))}\napp={yes(trust.changes_app(paths))}\ntree={tree}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
