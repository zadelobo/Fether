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
        if k.startswith(("GITHUB_", "ASC_", "RUNNER_", "FETHER_", "ACTIONS_")) or k in ("CLAUDE_OUTCOME", "ATTEMPT_NOTES", "ATTEMPT_DECISION", "ATTEMPT_PATCH", "NEW_SHA", "NEW_MODE"):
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


class Daemon:
    """Stands in for mrclib's simulated daemon: check.scenario()'s answers for one version, by default exactly what
    expected_trace.json recorded. notes adds daemon log lines, cutoff changes the watchdog, broken fails to start."""

    def __init__(self, notes=(), cutoff=125, broken=False, deaf=False):
        self.notes, self.cutoff, self.broken, self.deaf = list(notes), cutoff, broken, deaf
        self.expected = json.loads((WATCH / "expected_trace.json").read_text())

    def scenario(self, name: str) -> dict:
        import re
        if self.broken:
            return {"events": [], "daemon": ["no server"], "cli": ""}
        control = {"ev": "control", "ds": True, "enabled": True, "watchdog": True, "estop": False, "t": 1.0,
                   "mode": 1 if name == "auto" else 2, "opmode": self.expected["teleop_opmode"][0], "supports_opmodes": True}
        events = [{"ev": "ready", "server_ready": True}, control]
        if name == "teleop":
            events.append({"ev": "descriptors", "count": 1, "descriptors": [self.expected["descriptor"]]})
            for row in self.expected["trace"]:
                axes, b, am, bm = re.fullmatch(r"axes=(\[.*\]) buttons=(\w+) avail_axes=(\w+) avail_buttons=(\w+)", row).groups()
                events.append({"ev": "joysticks", "sticks": [{"axes": json.loads(axes), "buttons": int(b, 16),
                                                              "axes_mask": int(am, 16), "buttons_mask": int(bm, 16)}]})
        if name == "drop":
            events.append({**control, "t": 2.0, "watchdog": False})
        daemon = ["1234567: UDP disconnect timeout in daemon", "1234567: UDP disconnect timeout in daemon after 1234567",
                  f"1234567: Watchdog timeout in daemon after {self.cutoff}000000", *self.notes]
        cli = "robot replying\n[robot] teleop\nprobe tick\nprobe warning\n"
        return {"events": events, "daemon": daemon, "cli": cli.replace("robot replying", "") if self.deaf else cli}


OLD, NEWEST = "2027.1.0-alpha-1-119-gc10fca9", "2027.1.3"


@pytest.fixture
def run_check(check, tmp_path, monkeypatch):
    """Runs check.py --daily with the network, Docker, Swift and the daemon replaced. daemons maps an mrclib version
    to a Daemon; missing lists versions that cannot be downloaded."""
    def go(daemons=None, missing=(), state=None, newest=NEWEST, tags_fail=False, docker_fail=False, args=()):
        daemons = daemons or {}
        base = json.loads((WATCH / "baseline.json").read_text())["simulated"]

        def ls_tags(repo):
            if tags_fail:
                raise RuntimeError("git ls-remote: no route to host")
            return {check.DS_REPO: [base["ds"]], check.WPILIB_REPO: [base["wpilib"]],
                    check.SC_REPO: [base["systemcore_beta"], base["systemcore_alpha"]]}[repo]

        def fetch(url, dest=None, timeout=0):
            raise RuntimeError(f"fetch failed: {url}: HTTP Error 404: Not Found")

        def get_mrclib(v):
            if v in missing:
                return real_get(v)
            d = tmp_path / v
            d.mkdir(exist_ok=True)
            return d

        def ensure_docker():
            if docker_fail:
                raise RuntimeError("docker pull debian:trixie: no route to host")
        real_get, tested = check.get_mrclib, []
        expected = json.loads((WATCH / "expected_trace.json").read_text())
        monkeypatch.setattr(check, "WORK", tmp_path / "work")
        monkeypatch.setattr(check, "ls_tags", ls_tags)
        monkeypatch.setattr(check, "fetch", fetch)
        monkeypatch.setattr(check, "mrclib_versions", lambda: [OLD, newest])
        monkeypatch.setattr(check, "get_mrclib", get_mrclib)
        monkeypatch.setattr(check, "ensure_docker", ensure_docker)
        monkeypatch.setattr(check, "build_cli", lambda: Path("fether-cli"))
        monkeypatch.setattr(check, "swift_bin", lambda: "true")
        monkeypatch.setattr(check, "api_version", lambda d: expected["api_version"])
        monkeypatch.setattr(check, "header_digest", lambda d: expected["headers"])

        def scenario(d, cli, name, cli_args, seconds):
            if name == "teleop":
                tested.append(d.name)
            return daemons.get(d.name, Daemon()).scenario(name)
        monkeypatch.setattr(check, "scenario", scenario)
        out, argv = tmp_path / "check.json", ["--daily", *args]
        if state is not None:
            (tmp_path / "state.json").write_text(json.dumps(state))
            argv += ["--state", str(tmp_path / "state.json")]
        assert check.main([*argv, "--out", str(out)]) == 0
        return {**json.loads(out.read_text()), "tested": tested}
    return go
