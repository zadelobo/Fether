"""W5: what ships, in which order, and what a re-run does."""
import json
import os
import re
import subprocess

import pytest
import yaml

from conftest import RELEASE, ROOT, load

FLOW = yaml.safe_load((ROOT / ".github/workflows/release.yml").read_text())
JOBS = FLOW["jobs"]
CHECK = yaml.safe_load((ROOT / ".github/workflows/app-store-check.yml").read_text())
CHECK_JOBS = CHECK["jobs"]
ALL_JOBS = {**JOBS, **CHECK_JOBS}


@pytest.fixture
def repo(tmp_path, monkeypatch):
    """A checkout with v1.0.0 and three later commits, two of which change the app."""
    d = tmp_path / "repo"
    d.mkdir()
    monkeypatch.chdir(d)
    for k in ("GIT_AUTHOR", "GIT_COMMITTER"):
        monkeypatch.setenv(f"{k}_NAME", "t")
        monkeypatch.setenv(f"{k}_EMAIL", "t@t")
    git("init", "-q", "-b", "main")

    def commit(path, subject):
        (d / path).parent.mkdir(exist_ok=True)
        with open(d / path, "a") as f:
            f.write("x\n")
        git("add", "-A")
        git("commit", "-qm", subject)
        return git("rev-parse", "HEAD")
    commit("ios/a.swift", "First version")
    git("tag", "v1.0.0")
    shas = [commit("ios/a.swift", "Show the robot version (#30)"), commit("README.md", "Docs <!-- release:awaiting=9.9.9 --> @someone"),
            commit("ios/b.swift", "Protocol watch: answer the new hello 🚀 <b> (#31)")]
    return shas


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def run(issues, capsys, *argv, code=0):
    capsys.readouterr()
    try:
        got = issues.main(list(argv))
    except SystemExit as e:
        got = e.code
    assert (got == 0) == (code == 0), got
    return dict(l.split("=", 1) for l in capsys.readouterr().out.splitlines() if "=" in l)


# ---------------------------------------------------------------- the gate

def fix(github, files=("ios/a.swift",), labels=(), **kw):
    n = github.add_issue(labels=["protocol-watch"])["number"]
    return n, github.add_pr("protocol-watch/fix-1", files=files, labels=labels, body=f"Refs #{n}", merged=True, **kw)


def refused(github, issues, capsys, n, pr, why):
    before = json.dumps(github.items[n])
    for _ in range(2):  # a re-run comments no second time
        assert "release" not in run(issues, capsys, "gate", "--sha", pr["merge_commit_sha"], code=1)
    assert len(github.bodies(pr["number"])) == 1 and why in github.bodies(pr["number"])[0]
    assert json.dumps(github.items[n]) == before and github.bodies(n) == []  # the issues are left untouched
    assert github.statuses[pr["merge_commit_sha"]][0]["state"] == "failure"


def test_no_label(github, issues, capsys):
    n, pr = fix(github)
    refused(github, issues, capsys, n, pr, "no `robot-tested` label")


def test_a_label_from_before_the_last_commit(github, issues, capsys):
    n, pr = fix(github, committed_at="2026-12-05T00:00:00Z")
    github.add_label_event(pr["number"], "robot-tested", at="2026-12-04T00:00:00Z")
    refused(github, issues, capsys, n, pr, "older than its last commit")


def test_a_label_from_the_same_second_is_not_after(github, issues, capsys):
    n, pr = fix(github, committed_at="2026-12-05T00:00:00Z")
    github.add_label_event(pr["number"], "robot-tested", at="2026-12-05T00:00:00Z")
    refused(github, issues, capsys, n, pr, "older than its last commit")


def test_a_force_push_after_the_label(github, issues, capsys):
    """The new commit claims an old date, but GitHub saw when it arrived."""
    n, pr = fix(github, committed_at="2026-12-01T00:00:00Z")
    github.add_label_event(pr["number"], "robot-tested", at="2026-12-04T00:00:00Z")
    github.events[pr["number"]].append({"event": "head_ref_force_pushed", "created_at": "2026-12-05T00:00:00Z", "actor": {"login": "x"}})
    refused(github, issues, capsys, n, pr, "older than its last commit")


@pytest.mark.parametrize("who", ["claude[bot]", "stranger", "github-actions[bot]"])
def test_a_label_by_someone_else(github, issues, capsys, who):
    n, pr = fix(github)
    github.add_label_event(pr["number"], "robot-tested", actor=who)
    refused(github, issues, capsys, n, pr, "not added by zadelobo")


def test_a_label_that_someone_else_put_back(github, issues, capsys):
    n, pr = fix(github)
    github.add_label_event(pr["number"], "robot-tested")
    github.add_label_event(pr["number"], "robot-tested", event="unlabeled")
    github.add_label_event(pr["number"], "robot-tested", actor="claude[bot]")
    refused(github, issues, capsys, n, pr, "not added by zadelobo")


def test_the_right_label(github, issues, capsys):
    n, pr = fix(github)
    github.add_label_event(pr["number"], "robot-tested")
    got = run(issues, capsys, "gate", "--sha", pr["merge_commit_sha"])
    assert got == {"pr": str(pr["number"]), "app": "yes", "issues": str(n), "release": "yes"}
    assert github.bodies(pr["number"]) == [] and github.statuses[pr["merge_commit_sha"]][0]["state"] == "pending"


def test_labelled_after_the_refusal_then_re_run(github, issues, capsys):
    n, pr = fix(github)
    refused(github, issues, capsys, n, pr, "no `robot-tested` label")
    github.add_label_event(pr["number"], "robot-tested")
    assert run(issues, capsys, "gate", "--sha", pr["merge_commit_sha"])["release"] == "yes"


def test_needs_robot_test_counts_without_an_app_change(github, issues, capsys):
    n, pr = fix(github, files=["README.md"], labels=["needs-robot-test"])
    refused(github, issues, capsys, n, pr, "no `robot-tested` label")


def test_a_docs_fix_needs_no_label_and_ships_nothing(github, issues, capsys):
    n, pr = fix(github, files=["README.md"])
    assert run(issues, capsys, "gate", "--sha", pr["merge_commit_sha"])["release"] == "no"


def test_a_gate_re_run_keeps_the_recorded_progress(github, issues, capsys):
    n, pr = fix(github)
    sha = pr["merge_commit_sha"]
    github.add_label_event(pr["number"], "robot-tested")
    issues.main(["record", "--sha", sha, "--version", "1.0.1", "--build", "9.1", "--step", "uploaded"])
    issues.main(["fail", "--sha", sha])
    run(issues, capsys, "gate", "--sha", sha)
    assert issues.trust.release_state(github.gh, sha)["version"] == "1.0.1"


def manual(issues, capsys, monkeypatch, sha, *extra, ref="refs/heads/main", code=0):
    monkeypatch.setenv("GITHUB_REF", ref)
    return run(issues, capsys, "gate-manual", "--sha", sha, "--dry-run", "false", *extra, code=code)


def on_github(github, shas, *prs):
    for sha in shas:
        github.add_commit(sha)
    for sha, pr in zip(shas, prs):
        if pr:
            github.commits[sha]["_prs"] = [pr["number"]]


def test_a_hand_run_release_passes_the_same_gate(github, issues, capsys, monkeypatch, repo):
    a = github.add_pr("feature", files=["ios/a.swift"], merged=True)
    b = github.add_pr("other", files=["ios/b.swift"], merged=True)
    on_github(github, repo, a, None, b)
    github.add_label_event(a["number"], "robot-tested")
    manual(issues, capsys, monkeypatch, repo[-1], code=1)
    assert github.bodies(a["number"]) == [] and "Not released" in github.bodies(b["number"])[0]
    github.add_label_event(b["number"], "robot-tested")
    assert manual(issues, capsys, monkeypatch, repo[-1]) == {"release": "yes"}


def test_a_hand_run_release_refuses_an_app_change_with_no_pr(github, issues, capsys, monkeypatch, repo):
    on_github(github, repo)
    manual(issues, capsys, monkeypatch, repo[-1], code=1)


def test_the_override(github, issues, capsys, monkeypatch, repo, tmp_path):
    on_github(github, repo)
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "sum"))
    manual(issues, capsys, monkeypatch, repo[-1], "--override-reason", "   ", code=1)  # blank is no reason
    assert manual(issues, capsys, monkeypatch, repo[-1], "--override-reason", "Event tomorrow") == {"release": "yes"}
    assert "Event tomorrow" in (tmp_path / "sum").read_text()
    manual(issues, capsys, monkeypatch, repo[-1], "--override-reason", "x", ref="refs/heads/dev", code=1)


def test_a_dry_run_needs_no_gate(issues, capsys):
    assert run(issues, capsys, "gate-manual", "--sha", "a" * 40, "--dry-run", "true") == {"release": "yes"}


# ---------------------------------------------------------------- the commit list

def test_the_commit_list(github, issues, repo, tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "sum"))
    issues.main(["changes", "--sha", repo[-1], "--body", str(tmp_path / "c.md")])
    text = (tmp_path / "c.md").read_text()
    assert [bool(re.search(rf"- {s[:7]} \*\*App\*\*", text)) for s in repo] == [True, False, True]
    assert "since v1.0.0" in text and "First version" not in text and "(#30)" in text
    assert "<!--" not in text and "@someone" not in text and text.strip() in (tmp_path / "sum").read_text()
    issues.main(["publish", "--version", "1.0.1", "--sha", repo[-1], "--changes", str(tmp_path / "c.md"), "--override-reason", "Event tomorrow"])
    body = github.releases[0]["body"]
    assert repo[0][:7] in body and "Reason: Event tomorrow" in body and "compare/v1.0.0...v1.0.1" in body
    assert issues.trust.markers(body, "release:awaiting", ".*") == []


# ---------------------------------------------------------------- What's New

def note(*sections):
    return json.dumps({"sections": [{"title": t, "items": list(i)} for t, i in sections]})


def write_notes(issues, tmp_path, monkeypatch, answer):
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "sum"))
    monkeypatch.setenv("NOTES", answer)
    issues.main(["notes", "--out", str(tmp_path / "w")])
    return (tmp_path / "w").read_text(), (tmp_path / "sum").read_text()


def test_claude_reads_the_net_change_to_the_app(issues, repo, tmp_path):
    issues.main(["notes-input", "--sha", repo[-1], "--out", str(tmp_path / "in")])
    commits, diff = (tmp_path / "in/commits.md").read_text(), (tmp_path / "in/app.diff").read_text()
    assert "Show the robot version" in commits and "answer the new hello" in commits
    assert "Docs" not in commits and "First version" not in commits
    assert "ios/a.swift" in diff and "ios/b.swift" in diff and "README" not in diff


def test_claude_reads_everything_on_a_first_release(issues, repo, tmp_path):
    git("tag", "-d", "v1.0.0")
    issues.main(["notes-input", "--sha", repo[-1], "--out", str(tmp_path / "in")])
    assert "First version" in (tmp_path / "in/commits.md").read_text() and "new file" in (tmp_path / "in/app.diff").read_text()


def test_whats_new_is_plain_text_shown_before_the_approval(issues, tmp_path, monkeypatch, capsys):
    text, shown = write_notes(issues, tmp_path, monkeypatch, note(
        ("**Find your robot's Wi-Fi**", ["- Join it from the app 🚀", "Asks for the\npassword <once>", "See Settings > About"]), ("Also new", ["Shows Disabled"])))
    assert text == ("Find your robot's Wi-Fi\n- Join it from the app\n- Asks for the password once\n- See Settings, About\n\n"
                    "Also new\n- Shows Disabled\n")
    assert f"```text\n{text}```" in shown and "fixed line" not in shown and "::warning::" not in capsys.readouterr().out


@pytest.mark.parametrize("answer", [
    "", "null", "[]", "{", '{"sections": []}', '{"sections": ["x"]}', '{"sections": [{"title": "x", "items": "y"}]}',
    note(("", ["x"])), note(("x", [])), note(("x", ["🚀"])), note(("x", ["y" * 251])), note(("x" * 71, ["y"])),
    note(("x", ["y"] * 7)), note(*[("x", ["y"])] * 5), note(("x", ["See https://example.com"])), note(("x", ["Fixes #30"])),
    note(("x", ["Fix drafted by Claude Code"])), note(("x", ["Protocol watch: y"]))])
def test_an_unusable_answer_falls_back_to_the_fixed_line(issues, tmp_path, monkeypatch, capsys, answer):
    text, shown = write_notes(issues, tmp_path, monkeypatch, answer)
    assert text == issues.WHATS_NEW + "\n" and "**Claude wrote no usable text" in shown
    assert "::warning::" in capsys.readouterr().out


def test_a_text_too_long_for_the_app_store_is_refused_not_cut(issues):
    with pytest.raises(ValueError, match="App Store"):
        issues.render_notes(note(*[("x" * 70, ["y" * 250] * 6)] * 4))


def test_the_notes_job():
    job = JOBS["notes"]
    assert job["needs"] == "gate" and JOBS["release"]["needs"] == ["gate", "notes"]
    claude = next(s for s in job["steps"] if s.get("id") == "claude")
    # The full action refuses push events. The notes never stop a release.
    assert "/base-action@" in claude["uses"] and claude["continue-on-error"] is True
    args = claude["with"]["claude_args"]
    assert args.count('"Read,Glob,Grep"') == 2 and json.loads(re.search(r"--json-schema '(.*)'", args)[1])["required"] == ["sections"]
    assert (ROOT / claude["with"]["prompt_file"]).exists()
    submit = next(s for s in JOBS["release"]["steps"] if s.get("name") == "Submit for review")
    assert submit["env"]["WHATS_NEW"] == "${{ needs.notes.outputs.text }}" and "ASC" not in json.dumps(job)


# ---------------------------------------------------------------- App Store Connect

class FakeASC:
    """App Store Connect's versions, builds, submissions and phased releases, behind asc.call()."""

    def __init__(self):
        self.versions, self.builds, self.subs, self.phased, self.calls = {}, {}, {}, {}, []

    def version(self, v, state, build=None):
        self.versions[f"v{len(self.versions) + 1}"] = {"versionString": v, "appVersionState": state, "build": build}

    def call(self, method, path, body=None, query=None, missing_ok=False):
        self.calls.append((method, path, body))
        q, data, p = query or {}, (body or {}).get("data", {}), path.split("/")[2:]
        if p[0] == "apps":
            return {"data": [{"id": i, "attributes": {k: a[k] for k in ("versionString", "appVersionState")}} for i, a in self.versions.items()]}
        if p[0] == "builds":
            key = (q["filter[preReleaseVersion.version]"], q["filter[version]"])
            return {"data": [{"id": "b" + key[1], "attributes": {"processingState": self.builds[key]}}] if key in self.builds else []}
        if p[0] == "appStoreVersions":
            if method == "POST":
                self.version(data["attributes"]["versionString"], "PREPARE_FOR_SUBMISSION")
                return {"data": {"id": f"v{len(self.versions)}"}}
            v = self.versions[p[1]]
            if p[2:] == ["build"]:
                return {"data": {"id": v["build"]} if v["build"] else None}
            if p[2:] == ["relationships", "build"]:
                v["build"] = data["id"]
            elif p[2:] == ["appStoreVersionLocalizations"]:
                return {"data": [{"id": "loc"}]}
            elif p[2:] == ["appStoreVersionPhasedRelease"]:
                return {"data": {"id": self.phased[p[1]]}} if p[1] in self.phased else {}
            elif "versionString" in data["attributes"]:
                v["versionString"] = data["attributes"]["versionString"]
            return {}
        if p[0] == "appStoreVersionPhasedReleases":
            if method == "DELETE":
                self.phased = {k: v for k, v in self.phased.items() if v != p[1]}
            else:
                self.phased[data["relationships"]["appStoreVersion"]["data"]["id"]] = "ph1"
            return {}
        if p[0] == "reviewSubmissions":
            if len(p) == 1 and method == "GET":
                want = q["filter[state]"].split(",")
                return {"data": [{"id": i, "attributes": {"state": s["state"]}} for i, s in self.subs.items() if s["state"] in want]}
            if len(p) == 1:
                i = f"s{len(self.subs) + 1}"
                self.subs[i] = {"state": "READY_FOR_REVIEW", "items": []}
                return {"data": {"id": i}}
            s = self.subs[p[1]]
            if p[2:] == ["items"]:
                return {"data": [{"relationships": {"appStoreVersion": {"data": {"id": v}}}} for v in s["items"]]}
            if method == "PATCH":
                s["state"] = "COMPLETE" if data["attributes"].get("canceled") else "WAITING_FOR_REVIEW"
                for v in s["items"]:
                    self.versions[v]["appVersionState"] = "DEVELOPER_REJECTED" if s["state"] == "COMPLETE" else "WAITING_FOR_REVIEW"
            return {"data": {"attributes": {"state": s["state"]}}}
        if p[0] == "reviewSubmissionItems":
            rel = data["relationships"]
            self.subs[rel["reviewSubmission"]["data"]["id"]]["items"].append(rel["appStoreVersion"]["data"]["id"])
            return {}
        if p[0] == "appStoreVersionLocalizations":
            self.whats_new = data["attributes"]["whatsNew"]
            return {}
        raise AssertionError(f"{method} {path}")


@pytest.fixture
def apple():
    return FakeASC()


@pytest.fixture
def asc(apple, monkeypatch, tmp_path):
    mod = load(RELEASE / "asc.py")
    monkeypatch.setattr(mod, "call", apple.call)
    monkeypatch.setattr(mod.time, "sleep", lambda s: None)
    monkeypatch.setenv("ASC_APP_ID", "1")
    (tmp_path / "notes").write_text("What's new\n")
    return mod


def plan(asc, capsys, version="", build="", step="", tag="v1.0.0", new="58.1"):
    capsys.readouterr()
    asc.main(["plan", "--tag", tag, "--new-build", new, "--recorded-version", version, "--recorded-build", build, "--recorded-step", step])
    d = dict(l.split("=") for l in capsys.readouterr().out.splitlines())
    return d["version"], d["build"], d["upload"]


def submit(asc, tmp_path, phased="true", version="1.0.1", build="57.1"):
    asc.main(["submit", "--version", version, "--build", build, "--phased", phased, "--notes-file", str(tmp_path / "notes"), "--wait-minutes", "0"])


def test_plan_a_first_run(asc, apple, capsys):
    apple.version("1.0.0", "READY_FOR_DISTRIBUTION")
    assert plan(asc, capsys) == ("1.0.1", "58.1", "yes")
    apple.version("1.0.4", "READY_FOR_DISTRIBUTION")
    assert plan(asc, capsys) == ("1.0.5", "58.1", "yes")


@pytest.mark.parametrize("shipped,app_version,want", [
    ("1.0.0", "1.1.0", "1.1.0"),  # a person started a new minor version
    ("1.0.0", "1.0.0", "1.0.1"),
    ("1.1.0", "1.1.0", "1.1.1"),  # it shipped: patches follow it
    ("1.2.0", "1.1.0", "1.2.1")])
def test_plan_takes_a_newer_version_from_the_app(asc, apple, capsys, shipped, app_version, want):
    apple.version(shipped, "READY_FOR_DISTRIBUTION")
    capsys.readouterr()
    asc.main(["plan", "--tag", "v1.0.0", "--app-version", app_version, "--new-build", "58.1"])
    assert f"version={want}\n" in capsys.readouterr().out


def test_plan_does_not_use_up_a_number_that_never_shipped(asc, apple, capsys):
    apple.version("1.0.1", "PREPARE_FOR_SUBMISSION")
    assert plan(asc, capsys)[0] == "1.0.1"


@pytest.mark.parametrize("step,built,want", [
    ("versioned", None, ("1.0.1", "58.1", "yes")),  # the archive failed: same version, new build number
    ("versioned", "PROCESSING", ("1.0.1", "57.1", "no")),  # uploaded, but it stopped before recording that
    ("uploaded", None, ("1.0.1", "57.1", "no")),  # Apple does not list it yet
    ("uploaded", "VALID", ("1.0.1", "57.1", "no")),
    ("uploaded", "INVALID", ("1.0.1", "58.1", "yes")),  # Apple refused the build
    ("submitted", "VALID", ("1.0.1", "57.1", "no"))])
def test_plan_a_re_run(asc, apple, capsys, step, built, want):
    if built:
        apple.builds["1.0.1", "57.1"] = built
    assert plan(asc, capsys, "1.0.1", "57.1", step) == want


def test_plan_a_commit_that_only_has_a_tag(asc, capsys):
    assert plan(asc, capsys, "1.0.1") == ("1.0.1", "58.1", "yes")


def test_uploaded_but_not_submitted(asc, apple, tmp_path):
    apple.builds["1.0.1", "57.1"] = "VALID"
    submit(asc, tmp_path)
    v, = apple.versions.values()
    assert (v["versionString"], v["appVersionState"], v["build"]) == ("1.0.1", "WAITING_FOR_REVIEW", "b57.1")
    assert apple.whats_new == "What's new"


def test_submitting_again_changes_nothing(asc, apple, tmp_path, capsys):
    apple.builds["1.0.1", "57.1"] = "VALID"
    submit(asc, tmp_path)
    apple.calls.clear()
    submit(asc, tmp_path)
    assert {m for m, _, _ in apple.calls} == {"GET"} and "already submitted" in capsys.readouterr().out


def test_a_submission_left_half_done_is_finished(asc, apple, tmp_path):
    apple.builds["1.0.1", "57.1"] = "VALID"
    apple.version("1.0.1", "PREPARE_FOR_SUBMISSION", "b57.1")
    apple.subs["s1"] = {"state": "READY_FOR_REVIEW", "items": ["v1"]}
    submit(asc, tmp_path)
    assert list(apple.subs) == ["s1"] and apple.subs["s1"] == {"state": "WAITING_FOR_REVIEW", "items": ["v1"]}


def test_a_newer_build_replaces_an_older_submission(asc, apple, tmp_path):
    apple.version("1.0.1", "WAITING_FOR_REVIEW", "b50.1")
    apple.subs["s1"] = {"state": "WAITING_FOR_REVIEW", "items": ["v1"]}
    apple.builds["1.0.2", "57.1"] = "VALID"
    submit(asc, tmp_path, version="1.0.2")
    assert apple.subs["s1"]["state"] == "COMPLETE" and apple.versions["v1"]["versionString"] == "1.0.2"
    assert apple.versions["v1"]["appVersionState"] == "WAITING_FOR_REVIEW"


def test_phased_release(asc, apple, tmp_path):
    apple.builds["1.0.1", "57.1"] = "VALID"
    submit(asc, tmp_path)
    made = [(p, b["data"]) for m, p, b in apple.calls if m == "POST" and "Phased" in p]
    assert made == [("/v1/appStoreVersionPhasedReleases", {
        "type": "appStoreVersionPhasedReleases", "attributes": {"phasedReleaseState": "INACTIVE"},
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": "v1"}}}})]
    order = [p for m, p, _ in apple.calls if m != "GET"]
    assert order.index("/v1/appStoreVersionPhasedReleases") < order.index("/v1/reviewSubmissions")


def test_phased_off_turns_off_what_an_earlier_submission_set(asc, apple, tmp_path):
    apple.builds["1.0.1", "57.1"] = "VALID"
    apple.version("1.0.1", "PREPARE_FOR_SUBMISSION")
    apple.phased["v1"] = "ph1"
    submit(asc, tmp_path, phased="false")
    assert apple.phased == {}


# ---------------------------------------------------------------- GitHub side of a re-run

def test_the_recorded_progress_round_trips(github, issues, repo, capsys):
    sha = repo[-1]
    assert run(issues, capsys, "state", "--sha", sha) == {"version": "", "build": "", "step": ""}
    issues.main(["record", "--sha", sha, "--version", "1.0.1", "--build", "57.1", "--step", "uploaded"])
    issues.main(["fail", "--sha", sha])
    assert github.statuses[sha][0]["state"] == "failure"
    assert run(issues, capsys, "state", "--sha", sha) == {"version": "1.0.1", "build": "57.1", "step": "uploaded"}
    issues.main(["record", "--sha", sha, "--version", "1.0.1", "--build", "57.1", "--step", "released", "--done"])
    assert github.statuses[sha][0]["state"] == "success"


def test_an_old_run_cannot_replace_a_newer_release(github, issues, repo, capsys):
    git("tag", "v1.0.1", repo[-1])
    run(issues, capsys, "state", "--sha", repo[0], code=1)
    assert run(issues, capsys, "state", "--sha", repo[-1])["version"] == "1.0.1"


def publish(issues, tmp_path, sha):
    (tmp_path / "c.md").write_text("- a commit")
    issues.main(["publish", "--version", "1.0.1", "--sha", sha, "--changes", str(tmp_path / "c.md")])


def test_submitted_with_the_release_missing(github, issues, repo, tmp_path):
    publish(issues, tmp_path, repo[-1])
    assert github.tags["v1.0.1"] == repo[-1] and github.releases[0]["tag_name"] == "v1.0.1"


def test_the_release_exists(github, issues, repo, tmp_path):
    publish(issues, tmp_path, repo[-1])
    publish(issues, tmp_path, repo[-1])
    assert len(github.releases) == 1


def test_a_tag_on_another_commit_is_not_reused(github, issues, repo, tmp_path):
    github.tags["v1.0.1"] = "e" * 40
    with pytest.raises(SystemExit):
        publish(issues, tmp_path, repo[-1])


def test_a_github_outage_is_not_a_missing_release(github, issues, repo, tmp_path, monkeypatch):
    def down(*a, **k):
        raise RuntimeError("GET /releases: HTTP 502 Bad Gateway")
    monkeypatch.setattr(issues, "gh", down)
    with pytest.raises(RuntimeError):
        publish(issues, tmp_path, repo[-1])


def test_holding_twice_comments_once(github, issues):
    n, pr = fix(github)
    for _ in range(2):
        issues.main(["hold", "--pr", str(pr["number"]), "--issues", str(n), "--version", "1.0.1"])
    assert len(github.bodies(n)) == 1 and "awaiting-release" in github.label_names(n)


# ---------------------------------------------------------------- release.yml and app-store-check.yml

STEPS = [s.get("name", s.get("uses", s.get("run"))) for s in JOBS["release"]["steps"]]
KEYS = ("ASC_KEY_P8", "ASC_ISSUER_ID", "APPLE_TEAM_ID")


def test_the_order_of_the_steps():
    order = ["What an earlier run finished", "Version", "Record the version", "What this ships", "Archive", "Export and upload",
             "Record the upload", "Submit for review", "Record the submission", "Tag and GitHub release",
             "Hold the issues until the fix is live", "Record the release", "Record a failure"]
    assert [s for s in STEPS if s in order] == order


def test_a_dry_run_writes_nothing():
    for s in JOBS["release"]["steps"]:
        if re.search(r"issues\.py (record|publish|hold|fail)|asc\.py submit", s.get("run", "")):
            assert "env.DRY_RUN != 'true'" in s["if"], s["name"]


def test_the_failure_is_recorded_on_cancel_too():
    s = JOBS["release"]["steps"][-1]
    assert s["if"].startswith("(failure() || cancelled())") and "issues.py fail" in s["run"]


def test_the_apple_key_reaches_only_the_steps_that_call_apple():
    got = {(j, s.get("name")) for j, job in ALL_JOBS.items() for s in job["steps"] if any(k in json.dumps(s) for k in ("secrets.ASC", "secrets.APPLE"))}
    assert got == {("release", "Version"), ("release", "Archive"), ("release", "Export and upload"), ("release", "Submit for review"),
                   ("live", "What the App Store serves, and what App Review says")}
    for job in ALL_JOBS.values():
        assert "secrets." not in json.dumps(job.get("env", {}))
    assert "secrets." not in json.dumps([FLOW["env"], CHECK["env"]])


def test_no_step_has_both_the_apple_key_and_a_github_token():
    for job in ALL_JOBS.values():
        for s in job["steps"]:
            assert not ("secrets.ASC" in json.dumps(s) and "GITHUB_TOKEN" in json.dumps(s))


def test_the_key_file_is_removed_by_the_step_that_wrote_it():
    for s in JOBS["release"]["steps"]:
        if "AuthKey.p8" in s.get("run", ""):
            assert "trap 'rm -f \"$KEY\"' EXIT" in s["run"] and "unset ASC_KEY_P8" in s["run"]


def test_environments_and_permissions():
    assert {j: v.get("environment") for j, v in ALL_JOBS.items()} == {
        "gate": None, "notes": None, "release": "app-store", "watch-merge": None, "watch-release": None,
        "live": "app-store-read", "watch-live": None}
    assert {j: v["permissions"] for j, v in JOBS.items()} == {
        "gate": {"contents": "read", "issues": "write", "pull-requests": "write", "statuses": "write"},
        "notes": {"contents": "read"},
        "release": {"contents": "write", "issues": "write", "pull-requests": "read", "statuses": "write"},
        "watch-merge": {"actions": "write"}, "watch-release": {"actions": "write"}}
    assert FLOW["permissions"] == {} and JOBS["release"]["if"] == "needs.gate.outputs.release == 'yes'"


def when(job, event, inputs=None, **needs):
    """Evaluates a job's if: as GitHub would. needs maps a job to its result, or to (result, outputs)."""
    expr = " ".join(ALL_JOBS[job]["if"].split()).replace("always()", "True").replace("&&", " and ").replace("||", " or ")
    expr = re.sub(r"!(?!=)", " not ", expr)

    def value(m):
        path = m[0].split(".")
        if path[0] == "github":
            return repr(event)
        if path[0] == "inputs":
            return repr((inputs or {}).get(path[1]))
        got = needs.get(path[1], "skipped")
        result, outputs = got if isinstance(got, tuple) else (got, {})
        return repr(result if path[2] == "result" else outputs.get(path[3], ""))
    return bool(eval(re.sub(r"\b(?:github|inputs|needs)(?:\.[\w-]+)+", value, expr)))


def test_a_merged_or_refused_fix_starts_the_watch_before_the_approval():
    assert JOBS["watch-merge"]["needs"] == "gate"
    assert when("watch-merge", "push", gate=("success", {"pr": "32"}))
    assert when("watch-merge", "push", gate="failure")
    assert not when("watch-merge", "push", gate="success")  # any other push to main
    assert not when("watch-merge", "workflow_dispatch", gate="failure")


def test_a_release_starts_the_watch():
    assert JOBS["watch-release"]["needs"] == "release"
    for result in ("success", "failure", "cancelled"):
        assert when("watch-release", "push", release=result)
        assert when("watch-release", "workflow_dispatch", {"dry_run": False}, release=result)
        assert not when("watch-release", "workflow_dispatch", {"dry_run": True}, release=result)
    assert not when("watch-release", "push")


def test_news_from_the_app_store_starts_the_watch():
    assert CHECK_JOBS["watch-live"]["needs"] == "live"
    for event in ("workflow_dispatch", "schedule"):
        for result in ("success", "failure", "cancelled"):
            assert when("watch-live", event, live=(result, {"changed": "yes"}))
            assert not when("watch-live", event, live=(result, {"changed": "no"}))
        assert not when("watch-live", event, live="success")  # nothing was waiting


def test_what_starts_the_app_store_check():
    # The site's Worker names this file and sends no inputs. The schedule is the backup.
    assert CHECK[True] == {"workflow_dispatch": None, "schedule": [{"cron": "23 */2 * * *"}]}
    assert "if" not in CHECK_JOBS["live"]  # the same work, however it was started
    assert CHECK["concurrency"] == {"group": "app-store-check", "cancel-in-progress": False}
    assert CHECK["permissions"] == {} and CHECK["env"] == FLOW["env"]
    assert set(FLOW[True]) == {"push", "workflow_dispatch"}  # starting the check can never start a release


def test_how_the_watch_is_started():
    for job in ("watch-merge", "watch-release", "watch-live"):
        s, = ALL_JOBS[job]["steps"]
        assert s["run"] == 'gh workflow run protocol-watch.yml --repo "$GITHUB_REPOSITORY" --ref main -f test=false'
        assert "secrets." not in json.dumps(ALL_JOBS[job])


def test_a_refused_apple_key_still_closes_what_is_live():
    live = {s.get("id"): s for s in CHECK_JOBS["live"]["steps"]}
    assert live["store"]["continue-on-error"] is True and "steps.store" not in live["close"]["if"]
    last = CHECK_JOBS["live"]["steps"][-1]  # and the job is red all the same
    assert last["if"] == "always() && steps.store.outcome == 'failure'" and "exit 1" in last["run"]


@pytest.mark.parametrize("code", [0, 1])
def test_only_the_answer_of_the_live_step_becomes_an_output(tmp_path, code):
    """GitHub refuses an output file with any other line in it, such as "#30: closed"."""
    (tmp_path / "python3").write_text(f"#!/bin/bash\necho '#30: closed, 1.1.0 is live'\necho changed=yes\nexit {code}\n")
    (tmp_path / "python3").chmod(0o755)
    step = next(s for s in CHECK_JOBS["live"]["steps"] if s.get("id") == "close")
    got = subprocess.run(["bash", "-eo", "pipefail", "-c", step["run"]], capture_output=True, text=True, env={
        **os.environ, "PATH": f"{tmp_path}:{os.environ['PATH']}", "GITHUB_OUTPUT": str(tmp_path / "out"),
        "LIVE": "1.1.0", "REVIEW_VERSION": "", "REVIEW_STATE": ""})
    assert (got.returncode == 0) == (code == 0)
    assert (tmp_path / "out").read_text() == "changed=yes\n" and "#30: closed" in got.stderr


def test_the_inputs():
    inputs = FLOW[True]["workflow_dispatch"]["inputs"]
    assert inputs["phased"]["default"] is False and inputs["dry_run"]["default"] is True and inputs["override_reason"]["default"] == ""


def test_only_a_hand_run_release_can_be_phased():
    submit = next(s for s in JOBS["release"]["steps"] if s.get("name") == "Submit for review")
    assert submit["env"]["PHASED"] == "${{ github.event_name == 'workflow_dispatch' && inputs.phased }}"


def test_the_tools_are_pinned():
    req = (RELEASE / "requirements.txt").read_text().lower()
    assert re.search(r"^pyjwt==[\d.]+ ", req, re.M) and re.search(r"^cryptography==[\d.]+ ", req, re.M) and "--hash=sha256:" in req
    # Every line is a comment, a pin or a hash. One stray line and pip installs nothing, first noticed in a release.
    for line in req.splitlines():
        assert re.fullmatch(r"#.*|[a-z0-9-]+==\d[\d.]*( ;.*)? \\|    --hash=sha256:[0-9a-f]{64}( \\)?|    # via.*|\s*", line), line
    for flow in ("release", "app-store-check"):
        text = (ROOT / f".github/workflows/{flow}.yml").read_text()
        assert "brew install" not in text and text.count("--require-hashes") == 1
    assert re.search(r"VERSION=\d+\.\d+\.\d+ SHA=[0-9a-f]{64}", (RELEASE / "install_xcodegen.sh").read_text())


@pytest.mark.parametrize("flow", ["release", "app-store-check", "protocol-watch"])
def test_a_script_piped_into_tee_still_fails_the_step(flow):
    assert yaml.safe_load((ROOT / f".github/workflows/{flow}.yml").read_text())["defaults"]["run"]["shell"] == "bash"
