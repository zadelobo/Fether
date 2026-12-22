"""The bugs the pipeline had, each as the test that failed before its fix."""
from conftest import TAG_254, status_json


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
