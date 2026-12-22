"""The bugs the pipeline had, each as the test that failed before its fix."""
from conftest import OUTAGE, TAG_254, status_json

SUBMITTED = "<!-- release:store -->\nFether 1.0.1 is submitted to App Review\n<!-- /release:store -->"


def test_a_fork_pr_cannot_stop_a_fix_or_an_issue(github, should_attempt, run_report):
    github.add_pr("protocol-watch/x", author="stranger", repo="stranger/Fether")
    assert should_attempt(status_json(TAG_254)) == "yes"
    final = run_report(status_json(TAG_254))
    assert final["github"]["pr"] is None
    assert len(final["github"]["issues"]) == 1


def test_b_a_pr_that_only_changes_the_checker_is_never_ready_to_merge(github, run_report):
    pr = github.add_pr("protocol-watch/fix-20261221", files=["tools/protocol-watch/check.py"])
    final = run_report(status_json(TAG_254), status_json())  # its own checker finds nothing
    assert final["status"] == "red"
    assert final["headline"] == f"Fix PR #{pr['number']} changes the checker: a person must review it"
    assert final["github"]["pr"]["needs_checker_review"] is True


def test_c_a_strangers_awaiting_marker_is_ignored(github, store, issues, run_report):
    it = github.add_issue(labels=["protocol-watch", "awaiting-release"])
    github.add_comment(it["number"], "<!-- release:awaiting=1.0.1 -->")
    github.add_comment(it["number"], "<!-- release:awaiting=99.0.0 -->", author="stranger")
    final = run_report(status_json())
    assert "99.0.0" not in final["headline"]
    issues.main(["live", "--version", "1.0.1"])
    assert github.items[it["number"]]["state"] == "closed"


def awaiting(github):
    it = github.add_issue(labels=["protocol-watch", "awaiting-release"])
    github.add_comment(it["number"], "<!-- release:awaiting=1.0.1 -->")
    return it["number"]


def test_d_a_rejected_build_is_not_waiting_for_the_app_store(github, run_report):
    n = awaiting(github)
    github.add_release("1.0.1", SUBMITTED)
    github.add_comment(n, "**App Review did not approve Fether 1.0.1** (REJECTED).\n\n<!-- release:rejected=1.0.1 -->")
    final = run_report(status_json())
    assert final["status"] == "attention"
    assert final["app_store"]["problem"]["kind"] == "rejected"
    assert final["app_store"]["problem"]["version"] == "1.0.1"


def test_d_a_release_that_failed_before_submission_is_not_waiting_either(github, run_report):
    pr = github.add_pr("protocol-watch/fix-20261221", files=["ios/a.swift"], merged=True)
    awaiting(github)
    github.gh("POST", f"/statuses/{pr['merge_commit_sha']}", {"state": "failure", "context": "release/app-store",
                                                             "description": "version=1.0.1 build=9.1 step=versioned"})
    final = run_report(status_json())
    assert final["status"] == "attention"
    assert final["app_store"]["problem"]["kind"] == "release_failed"


def test_e_a_rejection_is_reported_while_the_store_serves_nothing(github, issues):
    n = awaiting(github)
    issues.main(["live", "--version", "", "--review-version", "1.0.1", "--review-state", "REJECTED"])
    assert any("did not approve Fether 1.0.1" in b for b in github.bodies(n))


def test_f_an_outage_is_not_a_fix_to_make(run_report, should_attempt):
    once = status_json(OUTAGE)
    assert should_attempt(once) == "no"
    final = run_report(once)
    assert final["status"] == "unknown"
    assert final["headline"] == "The check could not run"
    assert final["github"]["issues"] == []
