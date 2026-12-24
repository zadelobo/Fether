"""W3: every status means what it says."""
import itertools
import json

import pytest

from conftest import OUTAGE, TAG_254, WATCH, status_json

BASELINE = json.loads((WATCH / "baseline.json").read_text())


def test_the_priority_in_every_combination(report):
    """red over orange over yellow over attention over blue over green; unknown only without a break or change."""
    for change, error, pr, problem, pending in itertools.product([0, 1], [0, 1], ["", "ready", "robot"], [0, 1], [0, 1]):
        got = report.decide_color(change, error, pr, problem, pending)
        if change:
            want = {"": "red", "ready": "yellow", "robot": "orange"}[pr]
        elif error:
            want = "unknown"
        elif problem:
            want = "attention"
        else:
            want = "blue" if pending else "green"
        assert got == want, (change, error, pr, problem, pending)


def with_errors(*runs):
    """A status with OUTAGE today, after runs that had these error keys."""
    from findings import error_keys
    st = status_json(OUTAGE, status="unknown")
    keys = error_keys(st)
    st["history"] = [{"at": "x", "status": "unknown", "errors": keys if r else []} for r in runs] + \
                    [{"at": "y", "status": "unknown", "errors": keys}]
    return st


@pytest.mark.parametrize("before,attempt,issues", [([], "no", 0), ([False], "no", 0), ([True, False], "no", 0),
                                                   ([True], "yes", 1), ([False, True], "yes", 1)])
def test_an_error_needs_two_runs_in_a_row(github, should_attempt, run_report, before, attempt, issues):
    st = with_errors(*before)
    assert should_attempt(st) == attempt
    final = run_report(st)
    assert final["status"] == "unknown" and len(final["github"]["issues"]) == issues


def test_history_from_before_error_keys_counts_as_none(should_attempt):
    st = with_errors()
    st["history"].insert(0, {"at": "x", "status": "red", "accepted": False})
    assert should_attempt(st) == "no"


def test_a_different_error_is_a_first_one(should_attempt):
    st = with_errors(True)
    st["history"][0]["errors"] = ["0" * 12]
    assert should_attempt(st) == "no"


def test_an_error_next_to_a_change_stays_red(run_report, github):
    final = run_report(status_json(TAG_254, OUTAGE))
    assert final["status"] == "red" and [i["title"][-3:] for i in final["github"]["issues"]] == ["254"]


def test_a_dead_check_job_still_gives_a_status(report, tmp_path, github):
    prev = status_json(verified={"ds": "v1"})
    (tmp_path / "prev.json").write_text(json.dumps(prev))
    assert report.main(["report", "--status", str(tmp_path / "none.json"), "--prev", str(tmp_path / "prev.json"),
                        "--out", str(tmp_path / "f.json")]) == 0
    final = json.loads((tmp_path / "f.json").read_text())
    assert final["status"] == "unknown" and final["simulated"] == {"ds": "v1"} and len(final["history"]) == 2
    assert final["checked_at"] > prev["checked_at"] or final["checked_at"][:2] == "20"
    assert github.wrote() == []


def shipped(github, state="pending", description="version=1.0.1 build=9.1 step=submitted", **kw):
    n = github.add_issue(labels=["protocol-watch"], body="<!-- protocol-watch:finding=3e2190597a03 -->")["number"]
    pr = github.add_pr("protocol-watch/fix-1", files=["ios/a.swift"], body=f"Refs #{n}", merged=True, **kw)
    if state:
        github.gh("POST", f"/statuses/{pr['merge_commit_sha']}", {"state": state, "context": "release/app-store", "description": description})
    return n, pr


def test_a_release_under_way_is_blue_and_keeps_its_issues_open(github, run_report):
    """The issues get awaiting-release only once the build is submitted, which can take days of waiting for approval."""
    n, _ = shipped(github, description="version=1.0.1 build=9.1 step=versioned")
    final = run_report(status_json())
    assert (final["status"], final["headline"]) == ("blue", "The fix in Fether 1.0.1 is waiting for the App Store")
    assert github.items[n]["state"] == "open"


def test_a_failed_release_names_the_version_and_the_reason(github, run_report):
    shipped(github, "failure", "version=1.0.1 build=9.1 step=versioned | archive failed")
    final = run_report(status_json())
    assert (final["status"], final["headline"]) == ("attention", "The release of Fether 1.0.1 failed")
    assert final["app_store"]["problem"] == {"kind": "release_failed", "version": "1.0.1", "detail": "archive failed"}


def test_a_release_that_failed_after_the_github_release_step(github, run_report):
    shipped(github, "failure", "version=1.0.1 build=9.1 step=submitted | could not label")
    github.add_release("1.0.1", "<!-- release:store -->x<!-- /release:store -->")
    assert run_report(status_json())["status"] == "attention"


def test_a_merge_the_release_never_noticed(github, run_report):
    shipped(github, state=None)
    assert run_report(status_json())["app_store"]["problem"]["kind"] == "release_failed"


@pytest.mark.parametrize("lost", ["record", "commit"])
def test_a_live_fix_whose_record_is_gone(github, run_report, store, lost):
    """After a rewrite of the history, GitHub may drop the old merge commit, and the release's record with it."""
    _, pr = shipped(github, state=None)
    if lost == "commit":
        pr["merge_commit_sha"] = None
    github.add_release("1.0.1", "<!-- release:store -->Fether 1.0.1 is live on the App Store<!-- /release:store -->")
    store.version = "1.0.1"
    final = run_report(status_json())
    assert final["status"] == "green" and final["app_store"]["problem"] is None


@pytest.mark.parametrize("how", ["re-run", "newer release", "live"])
def test_a_failed_release_that_was_sorted_out(github, run_report, store, how):
    _, pr = shipped(github, "failure")
    if how == "re-run":
        github.gh("POST", f"/statuses/{pr['merge_commit_sha']}", {"state": "success", "context": "release/app-store", "description": "version=1.0.1"})
    elif how == "newer release":
        github.add_release("1.0.2", "<!-- release:store -->Fether 1.0.2 is live on the App Store<!-- /release:store -->")
    else:
        store.version = "1.0.1"
    assert run_report(status_json())["status"] == "green"


def test_a_strangers_commit_status_does_not_count(github, run_report):
    _, pr = shipped(github, "failure")
    github.statuses[pr["merge_commit_sha"]][0]["creator"]["login"] = "stranger"
    assert "recorded nothing" in run_report(status_json())["app_store"]["problem"]["detail"]


def release_after_review(github, issues, *states, serves=""):
    n = github.add_issue(labels=["protocol-watch", "awaiting-release"])["number"]
    github.add_comment(n, "<!-- release:awaiting=1.0.1 -->")
    github.add_release("1.0.1", "Install\n<!-- release:store -->\nsubmitted\n<!-- /release:store -->\nend")
    for s in states:
        issues.main(["live", "--version", serves, "--review-version", "1.0.1", "--review-state", s])
    return n


def test_rejected_then_resubmitted(github, issues, run_report, store):
    store.version = None  # never on sale yet: the first version was turned down
    n = release_after_review(github, issues, "REJECTED", "REJECTED")
    assert sum("did not approve" in b for b in github.bodies(n)) == 1
    final = run_report(status_json())
    assert (final["status"], final["headline"]) == ("attention", "App Review rejected Fether 1.0.1")
    assert final["app_store"]["problem"] == {"kind": "rejected", "version": "1.0.1", "detail": "REJECTED"}
    issues.main(["live", "--version", "", "--review-version", "1.0.1", "--review-state", "WAITING_FOR_REVIEW"])
    assert run_report(status_json())["status"] == "blue"
    body = github.releases[0]["body"]
    assert body.startswith("Install") and body.endswith("end") and "did not approve" not in body


def test_live_after_a_rejection(github, issues, run_report, store):
    n = release_after_review(github, issues, "REJECTED")
    store.version = "1.0.1"
    issues.main(["live", "--version", "1.0.1", "--review-version", "1.0.1", "--review-state", "READY_FOR_DISTRIBUTION"])
    assert github.items[n]["state"] == "closed" and "is live on the" in github.releases[0]["body"]
    assert run_report(status_json())["status"] == "green"


def test_live_is_green_before_the_release_workflow_closes_the_issues(github, issues, run_report, store):
    n = release_after_review(github, issues)
    assert run_report(status_json())["status"] == "blue"
    store.version = "1.0.1"
    final = run_report(status_json())
    assert final["status"] == "green" and final["app_store"]["awaiting"] == [] and not final["app_store"]["pending"]
    assert github.items[n]["state"] == "open"  # closing it is app-store-check.yml's job


def test_an_issue_waiting_for_a_later_version_is_still_blue(github, issues, run_report, store):
    n = release_after_review(github, issues)
    github.add_comment(n, "<!-- release:awaiting=1.0.2 -->")  # it came back, and a second fix ships
    store.version = "1.0.1"
    final = run_report(status_json())
    assert final["status"] == "blue" and final["app_store"]["awaiting"][0]["version"] == "1.0.2"


def test_the_release_workflow_says_when_the_status_changes(github, issues, capsys):
    release_after_review(github, issues)

    def news(version="", state=""):
        capsys.readouterr()
        issues.main(["live", "--version", version, "--review-version", "1.0.1" if state else "", "--review-state", state])
        return capsys.readouterr().out.splitlines()[-1]
    assert news("1.0", "WAITING_FOR_REVIEW") == news("1.0", "IN_REVIEW") == "changed=no"  # blue all along
    assert news("1.0", "REJECTED") == "changed=yes"
    assert news("1.0", "REJECTED") == "changed=no"
    assert news("1.0", "WAITING_FOR_REVIEW") == "changed=yes"
    assert news("1.0") == "changed=no"  # Apple refused the key
    assert news("1.0.1") == "changed=yes"
    assert news("1.0.1") == "changed=no"


def test_what_changed_before_a_failure_still_counts(github, issues, monkeypatch, capsys):
    release_after_review(github, issues)

    def down():
        raise RuntimeError("HTTP 502")
    monkeypatch.setattr(issues, "awaiting_issues", down)
    with pytest.raises(RuntimeError):
        issues.main(["live", "--version", "1.0.1"])
    assert capsys.readouterr().out.splitlines()[-1] == "changed=yes"


def test_a_change_beats_a_rejection(github, issues, run_report):
    release_after_review(github, issues, "REJECTED")
    final = run_report(status_json(TAG_254))
    assert final["status"] == "red" and final["app_store"]["problem"]["kind"] == "rejected"


# ---------------------------------------------------------------- check.py

def test_green_moves_simulated_and_never_robot_tested(run_check):
    out = run_check(state={"simulated": BASELINE["simulated"], "robot_tested": {"mrclib": "9.9.9"}})
    assert out["status"] == "green" and out["simulated"]["mrclib"] == "2027.1.3"
    assert out["robot_tested"] == BASELINE["robot_tested"] and "verified" not in out


def test_anything_else_keeps_simulated(run_check):
    from conftest import NEWEST, Daemon
    out = run_check({NEWEST: Daemon(["Unknown Tag 254"])})
    assert out["status"] == "red" and out["simulated"] == BASELINE["simulated"]


def test_an_old_state_with_only_verified_still_loads(run_check):
    out = run_check(state={"verified": {"mrclib": "2027.1.3", "ds": "v2027.0.0-alpha-7"}, "history": [{"at": "x", "status": "red"}]})
    assert out["simulated"]["mrclib"] == "2027.1.3" and out["robot_tested"] == BASELINE["robot_tested"]
    assert len(out["history"]) == 2


def test_the_old_widget_data_still_loads(run_check, check):
    out = run_check(state={"dsVerified": "2027.0.0-alpha-8", "systemcoreVerified": "2027.0.0-beta15 (220)",
                           "mrclibVerified": "2027.1.3", "history": ["r", "u", "a", "g"]})
    assert [h["status"] for h in out["history"][:4]] == ["red", "unknown", "attention", "green"]
    assert "mrclib" not in out["new"]


def test_an_outage_is_unknown_and_its_key_is_remembered(run_check):
    out = run_check(docker_fail=True)
    assert (out["status"], out["headline"]) == ("unknown", "The check could not run")
    assert out["history"][-1]["errors"] and out["simulated"] == BASELINE["simulated"]


def test_no_tags_is_unknown(run_check):
    assert run_check(tags_fail=True)["status"] == "unknown"


def test_only_baseline_json_holds_robot_tested():
    assert "systemcore_alpha" not in BASELINE["robot_tested"]  # no alpha unit was ever tested
