"""W4: a fix has to work with every supported mrclib version."""
import hashlib
import json
import re

import pytest

from conftest import NEWEST, OLD, WATCH, Daemon

TAG = "Unknown Tag 254"


def old_finding_key(text: str) -> str:
    """finding_key as it was when the issues on GitHub got their markers."""
    return hashlib.sha256(json.dumps(re.sub(r"\d+ ms", "N ms", text), sort_keys=True).encode()).hexdigest()[:12]


def found(out, level=None):
    return [f for f in out["findings"] if (f["level"] == level if level else f["level"] != "info")]


def test_every_supported_version_is_tested(run_check):
    out = run_check()
    assert out["status"] == "green" and out["tested"] == [NEWEST, OLD]
    assert [(r["mrclib"], r["newest"], r["result"]) for r in out["conformance_versions"]] == [(NEWEST, True, "passes"), (OLD, False, "passes")]


def test_a_newer_release_joins_them(run_check):
    assert run_check(newest="2027.2.0")["tested"] == ["2027.2.0", OLD, NEWEST]


def test_the_key_on_the_newest_version_has_not_changed(run_check, report):
    """Issue #13's marker, still matched with no migration."""
    f, = found(run_check({NEWEST: Daemon([TAG])}))
    assert f["text"] == f"New daemon message during the test: {TAG}" and f["mrclib"] == NEWEST
    assert report.finding_key(f) == old_finding_key(f["text"]) == "3e2190597a03"


@pytest.mark.parametrize("daemon,docker_fail", [(Daemon(cutoff=300), False), (Daemon(deaf=True), False), (Daemon(broken=True), False), (Daemon(), True)])
def test_other_texts_on_the_newest_version_keep_todays_wording(run_check, daemon, docker_fail):
    texts = [f["text"] for f in found(run_check({NEWEST: daemon}, docker_fail=docker_fail))]
    assert texts in (["Daemon watchdog cut the motors 300 ms after the last packet (verified 125 ms)"],
                     ["fether-cli never saw status replies (UDP 1110 robot to DS)"],
                     ["Conformance test could not run: mrclib simulated server did not start: no server"],
                     ["Conformance test could not run: docker pull debian:trixie: no route to host"])


def test_a_finding_on_an_old_version_names_it_in_text_and_key(run_check, report):
    f, = found(run_check({OLD: Daemon([TAG])}))
    assert f["text"] == f"On mrclib {OLD}: New daemon message during the test: {TAG}" and f["level"] == "change"
    assert report.finding_key(f) != "3e2190597a03"


@pytest.mark.parametrize("files", [["README.md"], ["ios/a.swift"]])
def test_a_finding_on_the_old_version_alone_blocks_yellow_and_orange(run_check, run_report, github, files):
    main = run_check({NEWEST: Daemon([TAG])})
    fixed_for_newest_only = run_check({OLD: Daemon([TAG])})
    pr = github.add_pr("protocol-watch/fix-1", files=files)
    final = run_report(main, fixed_for_newest_only)
    assert final["status"] == "red" and final["headline"] == f"Fix PR #{pr['number']} does not fix it yet"
    assert final["github"]["pr"]["findings_left"] == 1
    fixed = run_check()
    assert run_report(main, fixed)["status"] == ("orange" if files[0].startswith("ios/") else "yellow")


def test_the_note_on_what_is_left_names_the_version(report, tmp_path, run_check, capsys):
    out = run_check({NEWEST: Daemon([TAG]), OLD: Daemon([TAG])})
    (tmp_path / "s.json").write_text(json.dumps(out))
    report.main(["grade", "--status", str(tmp_path / "s.json"), "--notes", str(tmp_path / "n")])
    lines = [l for l in (tmp_path / "n").read_text().splitlines() if l.startswith("- ")]
    assert f"(mrclib {NEWEST})" in lines[0] and f"On mrclib {OLD}" in lines[1] and lines[1].count(OLD) == 1


def test_a_version_that_cannot_be_downloaded_is_an_error_not_a_break(run_check):
    out = run_check(missing=[OLD])
    f, = found(out)
    assert f["level"] == "error" and OLD in f["text"] and "could not be downloaded" in f["text"]
    assert out["status"] == "unknown" and out["tested"] == [NEWEST]  # the newest was still tested


def test_the_newest_version_missing_keeps_todays_error_and_tests_the_rest(run_check):
    out = run_check(missing=[NEWEST])
    f, = found(out)
    assert f["level"] == "error" and f["text"].startswith("Conformance test could not run: fetch failed: ") and NEWEST in f["text"]
    assert out["tested"] == [OLD]


def with_diffs(check, monkeypatch, tmp_path, diffs):
    """check.py reads its files from its own folder: give it one with this expected_diffs.json."""
    for name in ("baseline.json", "expected_trace.json", "probe_robot.cpp"):
        (tmp_path / name).write_bytes((WATCH / name).read_bytes())
    (tmp_path / "expected_diffs.json").write_text(json.dumps({"versions": diffs}))
    monkeypatch.setattr(check, "HERE", tmp_path)


def test_an_expected_difference_hides_only_itself(run_check, check, monkeypatch, tmp_path):
    listed = {"level": "change", "text": f"New daemon message during the test: {TAG}", "reason": "test"}
    with_diffs(check, monkeypatch, tmp_path, {OLD: [listed]})
    out = run_check({OLD: Daemon([TAG, "Unknown Tag 255"]), NEWEST: Daemon([TAG])})
    assert [f["text"] for f in found(out)] == [f"New daemon message during the test: {TAG}",  # another version
                                               f"On mrclib {OLD}: New daemon message during the test: Unknown Tag 255"]
    assert any(f["text"].startswith(f"Expected on mrclib {OLD} (test)") for f in found(out, "info"))


def test_an_expected_difference_needs_the_same_level(run_check, check, monkeypatch, tmp_path):
    with_diffs(check, monkeypatch, tmp_path, {OLD: [{"level": "info", "text": f"New daemon message during the test: {TAG}", "reason": "x"}]})
    assert len(found(run_check({OLD: Daemon([TAG])}))) == 1


def test_nothing_is_expected_to_differ_yet():
    assert not any(json.loads((WATCH / "expected_diffs.json").read_text())["versions"].values())


def test_the_time_of_each_version_is_in_the_job_summary(run_check, tmp_path, monkeypatch):
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "sum.md"))
    run_check({OLD: Daemon([TAG])})
    text = (tmp_path / "sum.md").read_text()
    assert re.search(rf"\| {NEWEST} \(newest\) \| passes \| [\d.]+ s \|", text)
    assert re.search(rf"\| {OLD} \| needs a fix \| [\d.]+ s \|", text)


def test_downloads_are_cached_whole(check, tmp_path, monkeypatch):
    import io
    import zipfile
    got = []

    def fetch(url, dest=None, timeout=0):
        got.append(url)
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as z:
            z.writestr("lib/libMrcLib.so", "x")
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(buf.getvalue() if len(got) != 2 else b"half a zip")
    builds = []

    def gpp(cmd, **k):
        builds.append(cmd)
        (tmp_path / "mrclib" / "1.0.0" / "probe_robot").write_text("bin")
        return __import__("subprocess").CompletedProcess(cmd, 0, "", "")
    monkeypatch.setattr(check, "WORK", tmp_path)
    monkeypatch.setattr(check, "fetch", fetch)
    monkeypatch.setattr(check, "run", gpp)
    with pytest.raises(check.DownloadError):
        check.get_mrclib("1.0.0")
    check.get_mrclib("1.0.0")
    check.get_mrclib("1.0.0")
    assert len(got) == 3 and len(builds) == 1  # headers once, the library again after the bad zip, one build
    (tmp_path / "mrclib/1.0.0/probe_robot.sha256").write_text("another source")
    check.get_mrclib("1.0.0")
    assert len(builds) == 2


def test_a_drafted_patch_may_not_add_an_expected_difference():
    from conftest import load
    assert load(WATCH / "patch_filter.py").path_problem("tools/protocol-watch/expected_diffs.json")
