from __future__ import annotations

import importlib.util
import json
import os
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
from fakes import FakeGitHub, FakeStore  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
WATCH = ROOT / "tools" / "protocol-watch"
RELEASE = ROOT / "tools" / "release"


def load(path: Path):
    """A fresh copy of a script, so its caches never leak between tests."""
    spec = importlib.util.spec_from_file_location(path.stem, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    """No token and no network: any test that needs either is wrong."""
    import socket

    def refuse(*a, **k):
        raise AssertionError("a test tried to use the network")
    for k in list(os.environ):
        if k.startswith(("GITHUB_", "ASC_", "RUNNER_", "FETHER_", "ACTIONS_")) or k in ("CLAUDE_OUTCOME", "ATTEMPT_NOTES", "ATTEMPT_DECISION"):
            monkeypatch.delenv(k)
    monkeypatch.setattr(socket.socket, "connect", refuse)


@pytest.fixture
def github():
    return FakeGitHub()


@pytest.fixture
def store():
    return FakeStore()


@pytest.fixture
def report(github, store, monkeypatch):
    mod = load(WATCH / "github_report.py")
    monkeypatch.setattr(mod, "gh", github.gh)
    monkeypatch.setattr(mod, "store_lookup", store.lookup)
    return mod


@pytest.fixture
def issues(github, monkeypatch):
    mod = load(RELEASE / "issues.py")
    monkeypatch.setattr(mod, "gh", github.gh)
    return mod


@pytest.fixture
def check():
    return load(WATCH / "check.py")


LATEST = {"ds": "v2027.1.0-beta", "systemcore_beta": "limelightosr-2027.1.0-beta-release-271", "mrclib": "2027.1.3"}
TAG_254 = {"level": "change", "text": "New daemon message during the test: Unknown Tag 254"}
OUTAGE = {"level": "error", "text": "Conformance test could not run: docker pull debian:trixie: no route to host"}


def status_json(*findings, status=None, history=None, **extra) -> dict:
    needs = any(f["level"] in ("break", "change", "error") for f in findings)
    status = status or ("red" if needs else "green")
    return {"status": status, "headline": "h", "checked_at": "2026-12-21T11:07Z", "latest": LATEST,
            "findings": list(findings), "report_md": "### Tested with",
            "history": history if history is not None else [{"at": "2026-12-21T11:07Z", "status": status}], **extra}


@pytest.fixture
def run_report(report, tmp_path):
    """Runs `github_report.py report` on a status, as the workflow does, and returns final.json."""
    def go(status: dict, pr_status: dict | None = None, *extra: str) -> dict:
        report._threads.clear()  # each run of the workflow is a new process
        (tmp_path / "status.json").write_text(json.dumps(status))
        argv = ["report", "--status", str(tmp_path / "status.json"), "--out", str(tmp_path / "final.json"), *extra]
        if pr_status is not None:
            (tmp_path / "pr.json").write_text(json.dumps(pr_status))
            argv += ["--pr-status", str(tmp_path / "pr.json")]
        assert report.main(argv) == 0
        return json.loads((tmp_path / "final.json").read_text())
    return go


@pytest.fixture
def should_attempt(report, tmp_path, capsys):
    """Runs `github_report.py should-attempt` and returns its last line, which the workflow reads."""
    def go(status: dict) -> str:
        report._threads.clear()
        (tmp_path / "s.json").write_text(json.dumps(status))
        assert report.main(["should-attempt", "--status", str(tmp_path / "s.json"), "--issues-out", str(tmp_path / "i.json")]) == 0
        return capsys.readouterr().out.strip().splitlines()[-1]
    return go
