"""What the pipeline already did and must keep doing."""
import json
import subprocess

import pytest

from conftest import LATEST, TAG_254, status_json

SLOW = {"level": "change", "text": "Daemon watchdog cut the motors 300 ms after the last packet (verified 125 ms)"}


def test_one_issue_per_finding_and_no_second_one(github, run_report):
    run_report(status_json(TAG_254))
    final = run_report(status_json(TAG_254))
    open_issues = [i for i in github.items.values() if i["state"] == "open"]
    assert len(open_issues) == 1 and final["github"]["issue"]["number"] == open_issues[0]["number"]
    assert open_issues[0]["title"] == "Protocol watch (2027.1): New daemon message during the test: Unknown Tag 254"
    assert github.bodies(open_issues[0]["number"]) == []  # same versions, nothing new to say
    assert {"protocol-watch", "systemcore-2027.1", "ds-2027.1"} <= github.label_names(open_issues[0]["number"])


def test_measured_times_do_not_make_a_new_finding(report):
    assert report.finding_key(SLOW) == report.finding_key({**SLOW, "text": SLOW["text"].replace("300", "311")})


def test_still_present_in_a_new_release(github, run_report):
    n = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    run_report(status_json(TAG_254, latest={**LATEST, "mrclib": "2027.1.4"}))
    assert [b.startswith("**Still present**") for b in github.bodies(n)] == [True]


def test_no_longer_seen_closes_the_issue(github, run_report):
    n = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    final = run_report(status_json())
    assert final["status"] == "green" and final["github"]["closed"] == [n]
    assert github.items[n]["state"] == "closed" and "**No longer seen**" in github.bodies(n)[-1]


def test_a_check_that_could_not_run_closes_nothing(github, run_report):
    n = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    run_report(status_json({"level": "error", "text": "boom"}))
    assert github.items[n]["state"] == "open"


def test_a_finding_that_comes_back_links_to_the_old_issue(github, run_report):
    old = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    run_report(status_json())
    new = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    assert new != old and f"tracked in #{old}" in github.items[new]["body"]


def test_awaiting_release_issues_stay_open_and_make_it_blue(github, run_report):
    n = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    github.items[n]["labels"].append({"name": "awaiting-release"})
    github.add_comment(n, "<!-- release:awaiting=1.0.1 -->")
    final = run_report(status_json())
    assert github.items[n]["state"] == "open"
    assert (final["status"], final["headline"]) == ("blue", "The fix in Fether 1.0.1 is waiting for the App Store")


@pytest.mark.parametrize("files,labels,color", [
    (["README.md"], [], "yellow"), (["README.md"], ["needs-robot-test"], "orange"),
    (["ios/Packages/FetherCore/Sources/FetherCore/DSConsole.swift"], [], "orange")])
def test_a_fix_pr_that_clears_the_check(github, run_report, files, labels, color):
    github.add_pr("protocol-watch/fix-20261221", files=files, labels=labels)
    final = run_report(status_json(TAG_254), status_json())
    assert final["status"] == color and final["history"][-1]["status"] == color
    assert final["github"]["issues"] == []  # the PR covers it


def test_a_fix_pr_that_does_not_clear_it(github, run_report):
    pr = github.add_pr("protocol-watch/fix-20261221")
    final = run_report(status_json(TAG_254), status_json(TAG_254))
    assert (final["status"], final["headline"]) == ("red", f"Fix PR #{pr['number']} does not fix it yet")


def test_attempts(github, should_attempt, run_report):
    assert should_attempt(status_json(TAG_254)) == "yes"  # new finding
    n = run_report(status_json(TAG_254))["github"]["issue"]["number"]
    assert should_attempt(status_json(TAG_254)) == "no"  # the open issue has seen these versions
    assert should_attempt(status_json(TAG_254, latest={**LATEST, "ds": "v2027.2.0"})) == "yes"  # a new release
    key = "3e2190597a03"
    pr = github.add_pr("protocol-watch/fix-1", body=f"<!-- protocol-watch:finding={key} -->", state="closed")
    pr["closed_at"] = pr["updated_at"] = "2027-01-01T00:00:00Z"
    assert should_attempt(status_json(TAG_254)) == "yes"  # you closed its fix PR: try again
    assert github.items[n]["state"] == "open"


def test_store_outage_does_not_stop_the_report(run_report, store):
    store.fail = True
    final = run_report(status_json())
    assert final["app_store"]["lookup_ok"] is False


def test_self_test_mode_opens_and_closes(github, report, tmp_path, monkeypatch):
    calls = []
    monkeypatch.setattr(report.subprocess, "run", lambda c, **k: calls.append(c) or subprocess.CompletedProcess(c, 0))
    monkeypatch.chdir(tmp_path)
    (tmp_path / "tools" / "protocol-watch").mkdir(parents=True)
    monkeypatch.setenv("GITHUB_RUN_ID", "77")
    github.branches = {"protocol-watch/test-77": "f" * 40}
    real, deleted = github.gh, []
    monkeypatch.setattr(report, "gh", lambda m, p, b=None: deleted.append(p) if m == "DELETE" else real(m, p, b))
    (tmp_path / "s.json").write_text(json.dumps(status_json()))
    assert report.main(["test", "--status", str(tmp_path / "s.json")]) == 0
    assert [i["state"] for i in github.items.values()] == ["closed", "closed"]
    assert deleted == ["/git/refs/heads/protocol-watch/test-77"]


def merged_fix(github, files=("ios/a.swift",), **kw):
    n = github.add_issue(labels=["protocol-watch"])["number"]
    return n, github.add_pr("protocol-watch/fix-20261221", body=f"Refs #{n}", files=files, merged=True, **kw)


def test_the_issues_close_once_the_store_serves_the_fix(github, issues):
    n, pr = merged_fix(github)
    issues.main(["hold", "--pr", str(pr["number"]), "--issues", str(n), "--version", "1.0.1"])
    assert "awaiting-release" in github.label_names(n)
    issues.main(["live", "--version", "1.0.0"])
    assert github.items[n]["state"] == "open"
    issues.main(["live", "--version", "1.0.1"])
    assert github.items[n]["state"] == "closed" and "awaiting-release" not in github.label_names(n)


def test_a_fix_without_an_app_change_closes_its_issues(github, issues):
    n, pr = merged_fix(github, files=["README.md"])
    issues.main(["resolve", "--pr", str(pr["number"]), "--issues", str(n)])
    assert github.items[n]["state"] == "closed"


def test_pending(github, issues, capsys):
    issues.main(["pending"])
    github.add_release("1.0.1", "<!-- release:store -->x<!-- /release:store -->")
    issues.main(["pending"])
    assert capsys.readouterr().out.split() == ["waiting=no", "waiting=yes"]
