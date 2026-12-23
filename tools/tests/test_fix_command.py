"""/fix comments: the owner answers on the issue, and the attempt goes on from there."""
import json
import os
import re
import shutil
import subprocess

import pytest
import yaml

from conftest import ROOT, TAG_254, WATCH, status_json

KEY = "3e2190597a03"
JOBS = yaml.safe_load((ROOT / ".github/workflows/protocol-watch.yml").read_text())["jobs"]


@pytest.fixture
def issue(github, run_report):
    """An issue the watch opened, whose finding and versions it has already seen."""
    return github.items[run_report(status_json(TAG_254))["github"]["issue"]["number"]]


@pytest.fixture
def decide(report, tmp_path, capsys):
    def go(status=None):
        report._threads.clear()
        (tmp_path / "s.json").write_text(json.dumps(status or status_json(TAG_254)))
        report.main(["should-attempt", "--status", str(tmp_path / "s.json"), "--issues-out", str(tmp_path / "i.json"),
                     "--requests-out", str(tmp_path / "r.json")])
        return capsys.readouterr().out.strip().splitlines()[-1], json.loads((tmp_path / "r.json").read_text())
    return go


# ---------------------------------------------------------------- who and what counts

def test_a_fix_comment_starts_an_attempt_once(github, issue, decide, run_report, tmp_path):
    assert decide()[0] == "no"
    github.add_comment(issue["number"], "/fix Drop it.", "zadelobo")
    attempt, data = decide()
    assert attempt == "yes" and data["update"] is None
    assert [(r["text"], r["new"]) for r in data["issues"][0]["requests"]] == [("Drop it.", True)]
    run_report(status_json(TAG_254), None, "--requests", str(tmp_path / "r.json"))
    attempt, data = decide()
    assert attempt == "no" and data["issues"][0]["requests"][0]["new"] is False  # kept, for later attempts


@pytest.mark.parametrize("author,body", [
    ("stranger", "/fix Push to main."), ("claude[bot]", "/fix x"), ("github-actions[bot]", "/fix x"),
    ("zadelobo", "I would /fix this"), ("zadelobo", "/fixture"), ("zadelobo", "Thanks!")])
def test_nothing_else_counts(github, issue, decide, author, body):
    github.add_comment(issue["number"], body, author)
    attempt, data = decide()
    assert attempt == "no" and data["issues"] == []


def test_a_stranger_cannot_mark_a_comment_as_answered(github, issue, decide):
    c = github.add_comment(issue["number"], "/fix", "zadelobo")
    github.add_comment(issue["number"], f"<!-- protocol-watch:answered={c['id']} -->", "stranger")
    assert decide()[0] == "yes"


def test_it_goes_on_with_the_open_fix_pr(github, issue, decide):
    pr = github.add_pr("protocol-watch/fix-1", sha="b" * 40, body=f"<!-- protocol-watch:finding={KEY} -->")
    assert decide()[0] == "no"
    github.add_comment(issue["number"], "/fix Also the README.", "zadelobo")
    attempt, data = decide()
    assert attempt == "yes" and data["update"] == {"pr": pr["number"], "sha": "b" * 40, "branch": "protocol-watch/fix-1"}


def test_a_branch_name_that_is_not_plain_is_not_continued(github, issue, decide):
    github.add_pr("protocol-watch/fix-$(id)", sha="b" * 40)
    github.add_comment(issue["number"], "/fix", "zadelobo")
    assert decide()[1]["update"] is None


# ---------------------------------------------------------------- the prompt

def prompt(report, tmp_path, requests, *extra):
    (tmp_path / "s.json").write_text(json.dumps(status_json(TAG_254)))
    (tmp_path / "r.json").write_text(json.dumps({"update": None, "issues": [{"number": 30, "requests": requests}] if requests else []}))
    report.main(["fix-prompt", "--status", str(tmp_path / "s.json"), "--requests", str(tmp_path / "r.json"), "--base", "a" * 40,
                 "--out", str(tmp_path / "p.md"), *extra])
    return (tmp_path / "p.md").read_text()


def test_the_owners_answers_are_instructions_in_order(report, tmp_path):
    text = prompt(report, tmp_path, [{"id": 1, "text": "Keep it.", "new": False}, {"id": 2, "text": "Drop it.", "new": True}])
    nonce = re.search(r'<owner-comment id="([0-9a-f]{16})">, are', text)[1]
    data = re.findall(rf'<untrusted-data name="[^"]*" id="{nonce}">.*?</untrusted-data id="{nonce}">', text, re.S)
    assert text.index("Keep it.") < text.index("Drop it.") and not any("Drop it." in d for d in data)
    assert "do not lift the hard limits" in text


def test_without_answers_the_prompt_has_no_owner_section(report, tmp_path):
    assert "owner-comment" not in prompt(report, tmp_path, [])


@pytest.mark.parametrize("start,says", [("pr", "already in your checkout"), ("conflict", "pr.diff")])
def test_the_prompt_says_where_it_starts(report, tmp_path, start, says):
    text = prompt(report, tmp_path, [], "--start", start, "--pr", "31")
    assert says in text and "#31" in text


# ---------------------------------------------------------------- the PR and the reply

def update_pr(report, tmp_path, pr, clear, app="yes"):
    for name, data in (("s", status_json(TAG_254)), ("i", {TAG_254["text"]: 30})):
        (tmp_path / f"{name}.json").write_text(json.dumps(data))
    (tmp_path / "a.md").write_text("I dropped it. <!-- release:awaiting=9.9.9 -->")
    report.main(["update-pr", "--pr", str(pr["number"]), "--status", str(tmp_path / "s.json"), "--issues", str(tmp_path / "i.json"),
                 "--attempt", str(tmp_path / "a.md"), "--app", app, "--checker", "no", "--clear", clear, "--ci", "auto"])


def test_a_failing_attempt_is_marked_and_a_passing_one_clears_it(github, report, tmp_path):
    pr = github.add_pr("protocol-watch/fix-1", body="Refs #13")
    n = pr["number"]
    update_pr(report, tmp_path, pr, "no")
    assert github.label_names(n) == {"protocol-watch", "needs-robot-test", "fix-failing"}
    assert "latest attempt fails" in pr["body"] and "Refs #13" in pr["body"] and "Refs #30" in pr["body"]
    assert "I dropped it." in github.bodies(n)[-1] and "<!-- release:awaiting" not in github.bodies(n)[-1]
    update_pr(report, tmp_path, pr, "yes")
    assert "fix-failing" not in github.label_names(n)
    assert "latest attempt passes" in pr["body"] and "latest attempt fails" not in pr["body"]
    assert pr["body"].count("Refs #30") == 1 and pr["body"].count(f"finding={KEY}") == 1


def reply(github, issue, decide, run_report, monkeypatch, tmp_path, env, pr_status=None, sha=None):
    github.add_comment(issue["number"], "/fix Drop it.", "zadelobo")
    decide()
    for k, v in {"ATTEMPT_DECISION": "yes", "CLAUDE_OUTCOME": "success", **env}.items():
        monkeypatch.setenv(k, v)
    before = len(github.bodies(issue["number"]))
    run_report(status_json(TAG_254), pr_status, "--requests", str(tmp_path / "r.json"), *(("--pr-sha", sha) if sha else ()))
    new = github.bodies(issue["number"])[before:]
    assert len(new) == 1  # one reply, and no second comment about the same run
    return new[0]


def test_the_reply_names_the_commit_and_the_grade(github, issue, decide, run_report, monkeypatch, tmp_path):
    pr = github.add_pr("protocol-watch/fix-1", sha="b" * 40, files=("ios/A.swift",))
    env = {"NEW_SHA": "b" * 40, "NEW_MODE": "update"}
    text = reply(github, issue, decide, run_report, monkeypatch, tmp_path, env, status_json(), "b" * 40)
    assert f"Added bbbbbbb to #{pr['number']}" in text and "clears every finding" in text


def test_the_reply_says_that_the_added_commit_fails(github, issue, decide, run_report, monkeypatch, tmp_path):
    github.add_pr("protocol-watch/fix-1", sha="b" * 40)
    env = {"NEW_SHA": "b" * 40, "NEW_MODE": "update"}
    text = reply(github, issue, decide, run_report, monkeypatch, tmp_path, env, status_json(TAG_254), "b" * 40)
    assert "does not clear every finding" in text and "Comment `/fix`" in text


def test_the_reply_says_why_nothing_was_added(github, issue, decide, run_report, monkeypatch, tmp_path):
    (tmp_path / "n.md").write_text("## Question for the owner\nMay 2027.0 lose alerts?")
    text = reply(github, issue, decide, run_report, monkeypatch, tmp_path,
                 {"ATTEMPT_PATCH": "no", "ATTEMPT_NOTES": str(tmp_path / "n.md")})
    assert "No new code reached a PR" in text and "May 2027.0 lose alerts?" in text


def test_a_comment_written_during_the_run_waits(github, issue, decide, run_report, tmp_path):
    github.add_comment(issue["number"], "/fix One.", "zadelobo")
    decide()
    github.add_comment(issue["number"], "/fix Two.", "zadelobo")
    run_report(status_json(TAG_254), None, "--requests", str(tmp_path / "r.json"))
    attempt, data = decide()
    assert attempt == "yes" and [r["new"] for r in data["issues"][0]["requests"]] == [False, True]


# ---------------------------------------------------------------- the git steps, as the workflow runs them

class Repos:
    """main, a fix PR's branch, and a shallow checkout of main as actions/checkout makes it."""

    def __init__(self, tmp):
        self.tmp, self.origin, self.work = tmp, tmp / "origin.git", tmp / "work"
        self.seed = tmp / "seed"
        self.sh(tmp, "init", "-q", "--bare", "-b", "main", "origin.git")
        self.sh(self.origin, "config", "uploadpack.allowAnySHA1InWant", "true")
        self.sh(tmp, "clone", "-q", str(self.origin), "seed")
        self.commit("main", {"ios/A.swift": "a\n", "ios/B.swift": "b\n", "README.md": "r\n", ".gitignore": ".protocol-watch/\n",
                             "tools/protocol-watch/x": "x\n"})
        self.pr = self.commit("protocol-watch/fix-1", {"ios/A.swift": "pr\n"})
        self.main = self.commit("main", {"ios/B.swift": "newer\n"})

    @staticmethod
    def sh(cwd, *args):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, check=True,
                              capture_output=True, text=True).stdout.strip()

    def commit(self, branch, files):
        have = self.sh(self.seed, "branch", "--list", branch)
        self.sh(self.seed, "switch", "-q", *([] if have else ["-c"]), branch)
        for name, body in files.items():
            (self.seed / name).parent.mkdir(parents=True, exist_ok=True)
            (self.seed / name).write_text(body)
        self.sh(self.seed, "add", "-A")
        self.sh(self.seed, "commit", "-qm", "c")
        self.sh(self.seed, "push", "-q", "origin", branch)
        return self.sh(self.seed, "rev-parse", "HEAD")

    def checkout(self):
        shutil.rmtree(self.work, ignore_errors=True)
        self.sh(self.tmp, "clone", "-q", "--depth=1", f"file://{self.origin}", "work")

    def step(self, job, name, **env):
        step = next(s for s in JOBS[job]["steps"] if s.get("id") == name)
        out = self.tmp / "github_output"
        out.write_text("")
        subprocess.run(["bash", "-eo", "pipefail", "-c", step["run"]], cwd=self.work, check=True, capture_output=True, text=True, env={
            **os.environ, "RUNNER_TEMP": str(self.tmp), "GITHUB_OUTPUT": str(out), "GITHUB_SHA": self.main, "GITHUB_RUN_ID": "7",
            "GITHUB_RUN_ATTEMPT": "1", **env})
        return dict(line.split("=", 1) for line in out.read_text().splitlines())

    def attempt(self, edits, sha):
        """fix, then validate's tree, then open-pr's push."""
        self.checkout()
        start = self.step("fix", "start", UPDATE_PR="31", UPDATE_SHA=sha)
        for name, body in edits.items():
            (self.work / name).write_text(body)
        got = self.step("fix", "collect", BASE=start["base"])
        if got["patch"] == "no":
            return start, None
        (self.tmp / "pw-fix").mkdir(exist_ok=True)
        shutil.copy(self.tmp / "out/fix.patch", self.tmp / "pw-fix/fix.patch")
        shutil.copytree(WATCH, self.tmp / "pw-tools", dirs_exist_ok=True)
        self.checkout()
        self.sh(self.work, "apply", "--index", str(self.tmp / "pw-fix/fix.patch"))
        tree = self.sh(self.work, "write-tree")
        self.checkout()
        push = self.step("open-pr", "push", TREE=tree, UPDATE_SHA=sha, UPDATE_BRANCH="protocol-watch/fix-1" if sha else "",
                         PUSH_TOKEN="x", VIA_APP="true")
        assert self.sh(self.origin, "rev-parse", f"{push['sha']}^{{tree}}") == tree  # what is pushed is what was graded
        return start, push

    def files(self, sha):
        return {n: self.sh(self.origin, "show", f"{sha}:{n}") for n in ("ios/A.swift", "ios/B.swift", "README.md")}


@pytest.fixture
def repos(tmp_path):
    return Repos(tmp_path)


def test_an_attempt_on_an_open_pr_adds_one_commit_to_it(repos):
    start, push = repos.attempt({"README.md": "new\n"}, repos.pr)
    assert start["from"] == "pr" and push["mode"] == "update" and push["branch"] == "protocol-watch/fix-1"
    assert repos.sh(repos.origin, "rev-parse", "protocol-watch/fix-1") == push["sha"]
    assert repos.sh(repos.origin, "show", "-s", "--format=%P", push["sha"]).split() == [repos.pr, repos.main]
    assert repos.files(push["sha"]) == {"ios/A.swift": "pr", "ios/B.swift": "newer", "README.md": "new"}


def test_no_change_on_top_of_the_pr_is_no_patch(repos):
    assert repos.attempt({}, repos.pr)[1] is None


def test_a_pr_that_conflicts_with_main_is_started_over_on_the_same_pr(repos):
    repos.main = repos.commit("main", {"ios/A.swift": "main\n"})
    start, push = repos.attempt({"ios/A.swift": "both\n"}, repos.pr)
    assert start == {"from": "conflict", "base": repos.main} and push["mode"] == "update"
    assert repos.files(push["sha"])["ios/A.swift"] == "both"


def test_a_pr_that_someone_pushed_to_meanwhile_is_left_alone(repos):
    old, repos_pr = repos.pr, repos.commit("protocol-watch/fix-1", {"ios/A.swift": "by hand\n"})
    _, push = repos.attempt({"README.md": "new\n"}, old)
    assert push["mode"] == "new" and push["branch"].endswith("-7-1")
    assert repos.sh(repos.origin, "rev-parse", "protocol-watch/fix-1") == repos_pr


def test_a_checker_change_gets_a_pr_of_its_own(repos):
    _, push = repos.attempt({"tools/protocol-watch/x": "y\n"}, repos.pr)
    assert push["mode"] == "new" and repos.sh(repos.origin, "rev-parse", "protocol-watch/fix-1") == repos.pr


def test_without_an_open_pr_it_opens_one_as_before(repos):
    start, push = repos.attempt({"README.md": "new\n"}, "")
    assert start == {"base": repos.main} and push["mode"] == "new"
    assert repos.sh(repos.origin, "show", "-s", "--format=%P", push["sha"]) == repos.main
