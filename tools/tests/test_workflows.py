"""W2, W5 and W6: what the workflow files allow, read from the YAML itself."""
import re

import pytest
import yaml

from conftest import ROOT

FILES = sorted((ROOT / ".github" / "workflows").glob("*.yml"))
FLOWS = {f.stem: yaml.safe_load(f.read_text()) for f in FILES}
WATCH = FLOWS["protocol-watch"]["jobs"]

READ = {"contents": "read"}
PERMISSIONS = {
    "protocol-watch": {
        "check": READ, "decide": {**READ, "issues": "read", "pull-requests": "read"}, "fix": READ, "validate": READ,
        "open-pr": {"contents": "write", "pull-requests": "write"}, "grade-pr": READ,
        "report": {**READ, "issues": "write", "pull-requests": "write"}, "publish": {"id-token": "write"},
        "self-test": {"contents": "write", "issues": "write", "pull-requests": "write"}},
    "app-store-check": {"live": {"contents": "write", "issues": "write"}, "watch-live": {"actions": "write"}},
    "fix-command": {"start": {"actions": "write", "issues": "write"}},
    "ci": {"tools": READ, "lint": READ, "swift-test": READ, "app-build": READ},
    # These two exchange the token for the Claude App's, which is how they comment. The site's Worker refuses it.
    "claude": {"claude": {**READ, "pull-requests": "read", "issues": "read", "id-token": "write", "actions": "read"}},
    "claude-code-review": {"claude-review": {**READ, "pull-requests": "read", "issues": "read", "id-token": "write"}},
}


def permissions(flow, job):
    return FLOWS[flow]["jobs"][job].get("permissions", FLOWS[flow].get("permissions"))


def steps(flow, job):
    return FLOWS[flow]["jobs"][job]["steps"]


def text(flow, job):
    return yaml.safe_dump(FLOWS[flow]["jobs"][job])


@pytest.mark.parametrize("flow,job", [(f, j) for f in PERMISSIONS for j in PERMISSIONS[f]])
def test_permissions(flow, job):
    assert permissions(flow, job) == PERMISSIONS[flow][job]


def test_every_job_is_in_the_table():
    assert {f: set(FLOWS[f]["jobs"]) for f in PERMISSIONS} == {f: set(j) for f, j in PERMISSIONS.items()}
    assert set(FLOWS) == set(PERMISSIONS) | {"release"}


def test_only_publish_has_an_oidc_token_in_the_watch():
    assert [j for j in WATCH if "id-token" in (permissions("protocol-watch", j) or {})] == ["publish"]
    everywhere = {(f, j) for f in FLOWS for j in FLOWS[f]["jobs"] if "id-token" in (permissions(f, j) or {})}
    assert everywhere == {("protocol-watch", "publish"), ("claude", "claude"), ("claude-code-review", "claude-review")}


def test_publish_only_uploads_the_final_status_from_main():
    assert WATCH["publish"]["needs"] == "report" and "github.ref == 'refs/heads/main'" in WATCH["publish"]["if"]
    s = steps("protocol-watch", "publish")
    assert [x.get("with", {}).get("name") for x in s] == ["pw-final", None] and "checkout" not in text("protocol-watch", "publish")


def test_the_needs_graph():
    needs = {j: set([n] if isinstance(n := v.get("needs", []), str) else n) for j, v in WATCH.items()}
    assert needs == {"check": set(), "decide": {"check"}, "fix": {"check", "decide"}, "validate": {"check", "decide", "fix"},
                     "open-pr": {"check", "decide", "fix", "validate"}, "grade-pr": {"check", "decide"},
                     "report": {"check", "decide", "fix", "validate", "open-pr", "grade-pr"}, "publish": {"report"},
                     "self-test": {"check"}}


def test_a_status_comes_out_whatever_failed():
    assert WATCH["report"]["if"].startswith("always()")
    assert WATCH["publish"]["if"].startswith("always() && needs.report.outputs.final == 'yes'")


@pytest.mark.parametrize("broken", [False, True])
def test_the_report_step_leaves_a_status_even_when_the_report_fails(tmp_path, broken):
    import json, os, subprocess, sys
    step = next(s for s in steps("protocol-watch", "report") if s.get("id") == "final")
    (tmp_path / "pw-check").mkdir()
    (tmp_path / "pw-check/status.json").write_text("{}")
    (tmp_path / "pw-check/prev.json").write_text(json.dumps({"status": "green", "verified": {"ds": "v1"}, "history": [{"at": "x", "status": "green"}]}))
    shim = tmp_path / "bin/python3"
    shim.parent.mkdir()
    shim.write_text(f"""#!/bin/bash
if [ "$2" = report ]; then {"exit 1" if broken else 'echo real > "$RUNNER_TEMP/out/final.json"; exit 0'}; fi
exec {sys.executable} "$@"
""")
    shim.chmod(0o755)
    out = tmp_path / "github_output"
    subprocess.run(["bash", "-eo", "pipefail", "-c", step["run"]], cwd=ROOT, check=True, capture_output=True, env={
        **os.environ, "PATH": f"{shim.parent}:{os.environ['PATH']}", "RUNNER_TEMP": str(tmp_path), "GITHUB_OUTPUT": str(out),
        "NEW_SHA": "", "PR_SHA": "", "STATUS_URL": "https://invalid.invalid"})
    assert out.read_text().split() == ["final=yes", f"failed={'yes' if broken else 'no'}"]
    if broken:
        final = json.loads((tmp_path / "out/final.json").read_text())
        assert final["status"] == "unknown" and final["simulated"] == {"ds": "v1"}
        assert [h["status"] for h in final["history"]] == ["green", "unknown"]
    # The job is red all the same.
    assert steps("protocol-watch", "report")[-1]["if"] == "steps.final.outputs.failed == 'yes'"


def test_the_fixing_agent_cannot_write():
    fix = WATCH["fix"]
    assert fix["timeout-minutes"] == 25
    assert "write" not in fix["permissions"].values()
    claude = next(s for s in fix["steps"] if "claude-code-action" in s.get("uses", ""))
    assert claude["with"]["github_token"] == "${{ github.token }}"
    assert claude["timeout-minutes"] < fix["timeout-minutes"]
    allowed = re.search(r'--allowedTools "([^"]+)"', claude["with"]["claude_args"])[1]
    assert not re.search(r"Bash\((git|git push|gh|python3|swift|bash|curl)[ :]*\*?\)", allowed)
    assert "FETHER_BOT_PRIVATE_KEY" not in text("protocol-watch", "fix")


def test_the_fixing_agent_does_not_inspect_the_library():
    claude = next(s for s in steps("protocol-watch", "fix") if "claude-code-action" in s.get("uses", ""))
    allowed, denied = (re.search(rf'--{k} "([^"]+)"', claude["with"]["claude_args"])[1] for k in ("allowedTools", "disallowedTools"))
    for tool in ("strings", "objdump", "nm"):
        assert f"Bash({tool}:*)" not in allowed and f"Bash({tool}:*)" in denied
    assert "Read(/${{ runner.temp }}/pw-work/mrclib/**)" in denied
    # Only the headers leave the check job.
    uploads = [s["with"] for s in steps("protocol-watch", "check") if "upload-artifact" in s.get("uses", "")]
    assert [u["path"] for u in uploads if "mrclib" in u["path"]] == ["${{ runner.temp }}/pw-work/mrclib/*/headers/"]
    for f in ("FIXING.md", "github_report.py"):
        assert "Never disassemble, decompile or inspect the mrclib library" in (ROOT / "tools/protocol-watch" / f).read_text()


@pytest.mark.parametrize("flow,job", [(f, j) for f in FLOWS for j in FLOWS[f]["jobs"]])
def test_checkouts_keep_no_credentials(flow, job):
    for s in steps(flow, job):
        if s.get("uses", "").startswith("actions/checkout@") and (flow, job) not in {
                ("protocol-watch", "self-test"),  # pushes its test branch
                ("claude", "claude"), ("claude-code-review", "claude-review")}:  # the action manages git itself
            assert s["with"]["persist-credentials"] is False


@pytest.mark.parametrize("job", ["validate", "grade-pr"])
def test_grading_uses_the_trusted_copy_and_no_secrets(job):
    t = text("protocol-watch", job)
    assert "secrets." not in t and "github.token" not in t
    runs = "\n".join(s.get("run", "") for s in steps("protocol-watch", job))
    assert runs.index("cp -R tools/protocol-watch") < runs.index("check.py")
    assert set(re.findall(r"\S*check\.py", runs)) == {'"$RUNNER_TEMP/pw-tools/check.py'}


def test_open_pr_runs_nothing_from_the_patch():
    runs = [s.get("run", "") for s in steps("protocol-watch", "open-pr")]
    # Which files the patch changes is judged here, not taken from the job that ran its code.
    assert "patch_filter.py" in text("protocol-watch", "open-pr")
    assert not re.search(r"needs\.validate\.outputs\.(app|checker)", text("protocol-watch", "open-pr"))
    assert "cp -R" in runs[1]  # before anything is downloaded or applied
    for r in runs[2:]:
        for script in re.findall(r"python3 (\S+)", r):
            assert script.startswith('"$RUNNER_TEMP/pw-tools/')
        assert "swift" not in r and "check.py" not in r
    assert 'git write-tree)" = "$TREE"' in "\n".join(runs)


def test_jobs_that_run_untrusted_code_never_write_a_cache():
    for job in ("fix", "validate", "grade-pr"):
        assert not re.search(r"uses: actions/cache@", text("protocol-watch", job))


@pytest.mark.parametrize("path", FILES, ids=lambda f: f.name)
def test_every_action_is_pinned(path):
    uses = re.findall(r"^\s*-?\s*uses:\s*(.+)$", path.read_text(), re.M)
    assert uses or path.stem == "fix-command"
    for u in uses:
        assert re.fullmatch(r"[\w.-]+/[\w./-]+@[0-9a-f]{40} # v\d+\.\d+\.\d+", u), u


def test_the_docker_image_is_pinned(check):
    assert re.fullmatch(r"debian:trixie@sha256:[0-9a-f]{64}", check.TRIXIE)


def test_the_daemon_runs_as_x86_64(check, monkeypatch, tmp_path):
    cmds = []

    def run(cmd, **k):
        cmds.append(cmd)
        return __import__("subprocess").CompletedProcess(cmd, int("inspect" in cmd), "", "")
    monkeypatch.setattr(check, "run", run)
    check.ensure_docker()
    assert cmds[-1] == ["docker", "pull", "-q", "--platform", "linux/amd64", check.TRIXIE]


def test_the_claude_review_skips_prs_without_secrets():
    """A fork's PR gets no secrets, so a contributor would only see the review fail."""
    assert FLOWS["claude-code-review"]["jobs"]["claude-review"]["if"] == (
        "github.event.pull_request.head.repo.full_name == github.repository && github.actor != 'dependabot[bot]'")


def test_dependabot_watches_the_actions():
    d = yaml.safe_load((ROOT / ".github/dependabot.yml").read_text())
    assert [u["package-ecosystem"] for u in d["updates"]] == ["github-actions"]


@pytest.mark.parametrize("path", FILES, ids=lambda f: f.name)
def test_no_untrusted_text_is_pasted_into_a_script(path):
    """${{ }} inside run: is replaced before bash reads it, so anything a stranger can write there is code."""
    for job in yaml.safe_load(path.read_text())["jobs"].values():
        for s in job["steps"]:
            assert "${{" not in s.get("run", ""), s


def test_ci():
    on = FLOWS["ci"][True]  # YAML reads the key "on" as true
    assert set(on) == {"pull_request"} and "secrets." not in (ROOT / ".github/workflows/ci.yml").read_text()
    t = {j: text("ci", j) for j in FLOWS["ci"]["jobs"]}
    assert "pytest" in t["tools"] and "lint.sh" in t["lint"] and "swift test" in t["swift-test"]
    assert "CODE_SIGNING_ALLOWED=NO" in t["app-build"] and "generic/platform=iOS" in t["app-build"]
    assert FLOWS["ci"]["jobs"]["app-build"]["runs-on"] == "macos-15"
    for job in ("tools", "app-build"):  # the release's own two machines
        assert "--require-hashes -r tools/release/requirements.txt" in t[job]


def test_the_schedule_keeps_its_lead_over_the_widget_all_year():
    import datetime as dt
    from zoneinfo import ZoneInfo
    s, = FLOWS["protocol-watch"][True]["schedule"]
    assert s == {"cron": "7 5 * * *", "timezone": "America/Chicago"}
    widget = yaml.safe_load((ROOT / "tools/protocol-watch/widget/widget.json").read_text())["updates"][0]["cron"]
    zone, minute, hour = re.match(r"CRON_TZ=(\S+) (\d+) (\d+) ", widget).groups()
    for month in (1, 7):  # both sides of daylight saving time
        at = lambda h, m, z: dt.datetime(2027, month, 1, h, m, tzinfo=ZoneInfo(z))
        assert at(int(hour), int(minute), zone) - at(5, 7, s["timezone"]) == dt.timedelta(minutes=45)


def test_only_the_owners_fix_comment_on_an_open_watch_issue_starts_a_run():
    flow, job = FLOWS["fix-command"], FLOWS["fix-command"]["jobs"]["start"]
    assert flow[True] == {"issue_comment": {"types": ["created"]}}  # an edit starts nothing
    for part in ("comment.user.login == 'zadelobo'", "startsWith(github.event.comment.body, '/fix')",
                 "!github.event.issue.pull_request", "issue.state == 'open'", "'protocol-watch')"):
        assert part in job["if"]
    assert "||" not in job["if"] and "secrets." not in text("fix-command", "start")
    assert "issue_comment" not in FLOWS["protocol-watch"][True]  # strangers' comments never enter the watch's queue


@pytest.mark.parametrize("body,starts", [("/fix", True), ("/fix drop it", True), ("/fix\ndrop it", True),
                                         ("/fixture", False), ("/fix-it", False)])
def test_what_counts_as_the_command(tmp_path, body, starts):
    import os, subprocess
    log = tmp_path / "log"
    (tmp_path / "gh").write_text(f'#!/bin/bash\necho "$*" >> {log}\n')
    (tmp_path / "gh").chmod(0o755)
    subprocess.run(["bash", "-eo", "pipefail", "-c", steps("fix-command", "start")[0]["run"]], check=True, capture_output=True,
                   env={**os.environ, "PATH": f"{tmp_path}:{os.environ['PATH']}", "BODY": body, "COMMENT": "5",
                        "GITHUB_REPOSITORY": "zadelobo/Fether"})
    calls = log.read_text() if log.exists() else ""
    assert ("workflow run protocol-watch.yml" in calls) == starts and ("comments/5/reactions" in calls) == starts
    assert "drop it" not in calls


def test_the_fix_job_uses_its_trusted_copy():
    runs = [s.get("run", "") for s in steps("protocol-watch", "fix")]
    copy = next(i for i, r in enumerate(runs) if "cp -R tools/protocol-watch" in r)
    assert copy < next(i for i, r in enumerate(runs) if "git merge" in r or "merge -q" in r)  # before the PR's code
    assert set(re.findall(r"python3 (\S+)", "\n".join(runs))) == {'"$RUNNER_TEMP/pw-tools/github_report.py"'}
