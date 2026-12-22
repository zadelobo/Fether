#!/usr/bin/env python3
"""Fether protocol watch.

Checks for new releases of the FIRST Driver Station, the Systemcore image and
mrclib (the library that carries the Systemcore's Driver Station server), then
drives mrclib's simulated daemon with fether-cli and compares what it decodes
with the trace recorded against the version Fether was verified on.

Writes a status JSON (see README.md) with a verdict:
  green    no new release, or a new release that decodes Fether exactly as before
  red      the new daemon decodes Fether differently or not at all, or behaves
           differently in the test (a finding at level break or change)
  unknown  the check itself could not run, which says nothing about Fether
           (only findings at level error)

    python3 check.py [--state STATE.json] [--out status.json] [--force]
                     [--mrclib VERSION] [--record-trace]

--state is the previous status JSON (its simulated versions and history);
without it baseline.json is used. --accept, after a human review, moves the
simulated versions to that state's latest ones before checking. Nothing here
moves robot_tested: only a reviewed commit to baseline.json does.
--force runs the conformance test even when nothing is new. --daily also runs
FetherCore's tests, so the checked-out Fether code is tested every time.
--record-trace writes expected_trace.json from the run (use with the baseline
mrclib only).
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from findings import error_keys, overall, steady  # noqa: E402

REPO = HERE.parent.parent
PKG = REPO / "ios" / "Packages" / "FetherCore"
WORK = Path(os.environ.get("PROTOCOL_WATCH_WORK", "/tmp/protocol-watch"))
MAVEN = "https://frcmaven.wpi.edu/artifactory/development-2027/org/wpilib/mrclib/mrclib-cpp"
DS_REPO = "https://github.com/wpilibsuite/FirstDriverStation-Public"
SC_REPO = "https://github.com/LimelightVision/systemcore-os-public"
WPILIB_REPO = "https://github.com/wpilibsuite/allwpilib"
# Pinned to a digest, so a changed image cannot change a result. Raise it by hand: Dependabot does not read this file.
TRIXIE = "debian:trixie@sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c"
AMD64 = ("--platform", "linux/amd64")  # mrclib is x86-64 only, whatever this machine is
# Lines in the Systemcore changelog that may touch the DS link.
KEYWORDS = re.compile(
    r"\bDS\b|driver ?station|mrccomm|netcomm|joystick|gamepad|op ?mode|control data|"
    r"e-?stop|\b1110\b|\b1740\b|robot console",
    re.I,
)
# Daemon log lines worth comparing between versions (decode complaints, drops).
DAEMON_NOTES = re.compile(r"unknown|invalid|colliding|crc|drop|mismatch|error|fail|timeout", re.I)
DAEMON_IGNORE = re.compile(r"^NT: |^RT Failures")


def log(msg: str) -> None:
    print(f"[watch] {msg}", file=sys.stderr, flush=True)


def run(cmd, **kw) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, text=True, capture_output=True, **kw)


def fetch(url: str, dest: Path | None = None, timeout: int = 300) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "fether-protocol-watch"})
    last = None
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                data = r.read()
            if dest:
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(data)
            return data
        except Exception as e:  # network hiccups through the proxy
            last = e
            time.sleep(5 * (attempt + 1))
    raise RuntimeError(f"fetch failed: {url}: {last}")


# ---------------------------------------------------------------- versions

def ls_tags(repo: str) -> list[str]:
    last = ""
    for attempt in range(4):
        p = run(["git", "ls-remote", "--tags", repo], timeout=120)
        if p.returncode == 0:
            return sorted({l.split("refs/tags/")[1].removesuffix("^{}") for l in p.stdout.splitlines() if "refs/tags/" in l})
        last = p.stderr.strip()
        time.sleep(10 * (attempt + 1))
    raise RuntimeError(f"git ls-remote {repo}: {last}")


def semver_key(v: str):
    m = re.match(r"v?(\d+)\.(\d+)(?:\.(\d+))?(?:-(alpha|beta|rc)-?(\d+))?", v)
    if not m:
        return (0,)
    y, ma, mi, pre, n = m.groups()
    rank = {"alpha": 0, "beta": 1, "rc": 2, None: 3}[pre]
    return (int(y), int(ma), int(mi or 0), rank, int(n or 0))


def latest_ds(tags: list[str]) -> str:
    cands = [t for t in tags if re.match(r"v\d{4}\.", t)]
    return max(cands, key=semver_key)


def latest_systemcore(tags: list[str], track: str) -> str:
    """Highest build number on a hardware track. Beta/official hardware tags
    contain 'beta' (limelightosr-2027.0.0-beta15-220, -2027.1.0-beta-release-271);
    alpha hardware tags contain 'alpha'."""
    best, best_n = "", -1
    for t in tags:
        if not t.startswith("limelightosr-20") or track not in t:
            continue
        m = re.search(r"-(\d+)$", t)
        if m and int(m.group(1)) > best_n:
            best, best_n = t, int(m.group(1))
    return best


def year_major(v: str) -> str:
    m = re.search(r"(\d{4})\.(\d+)", v)
    return f"{m.group(1)}.{m.group(2)}" if m else "?"


def mrclib_versions() -> list[str]:
    xml = fetch(f"{MAVEN}/maven-metadata.xml", timeout=60).decode()
    return re.findall(r"<version>([^<]+)</version>", xml)


def latest_mrclib_release(versions: list[str]) -> str:
    rel = [v for v in versions if re.fullmatch(r"\d+\.\d+\.\d+", v)]
    return max(rel, key=lambda v: tuple(int(x) for x in v.split("."))) if rel else versions[-1]


def systemcore_changelog_since(verified_tag: str) -> list[str]:
    """Changelog lines from the Systemcore README above the section that links
    the verified release."""
    d = WORK / "systemcore-os-public"
    if d.exists():
        shutil.rmtree(d)
    p = run(["git", "clone", "-q", "--depth", "1", SC_REPO, str(d)], timeout=600,
            env={**os.environ, "GIT_LFS_SKIP_SMUDGE": "1"})
    if p.returncode != 0:
        raise RuntimeError(f"clone systemcore-os-public: {p.stderr.strip()}")
    text = (d / "README.md").read_text(errors="replace")
    lines, heading = [], ""
    for line in text.splitlines():
        if line.startswith("## "):
            if verified_tag in line:
                break
            heading = re.sub(r"\]\([^)]*\)", "]", line[3:]).strip()
            continue
        if line.startswith("#"):
            continue
        if KEYWORDS.search(line) and line.strip():
            lines.append(f"{heading}: {line.strip().lstrip('*- ').strip()}")
    return lines


# ---------------------------------------------------------------- toolchain

SWIFT_URL = "https://download.swift.org/swift-6.0.3-release/ubuntu2404/swift-6.0.3-RELEASE/swift-6.0.3-RELEASE-ubuntu24.04.tar.gz"


def swift_bin() -> str:
    for c in [os.environ.get("SWIFT_BIN"), shutil.which("swift"), "/opt/swift/usr/bin/swift",
              str(WORK / "swift" / "usr" / "bin" / "swift")]:
        if c and Path(c).exists():
            return c
    # Not installed (no environment setup script): fetch the toolchain into the work folder.
    log("installing Swift 6.0.3")
    dest = WORK / "swift"
    dest.mkdir(parents=True, exist_ok=True)
    p = run(["bash", "-c", f"curl -fsSL '{SWIFT_URL}' | tar xz -C '{dest}' --strip-components=1"], timeout=1800)
    if p.returncode != 0:
        raise RuntimeError(f"Swift install failed: {p.stderr.strip()[-500:]}")
    return str(dest / "usr" / "bin" / "swift")


def build_cli() -> Path:
    log("building fether-cli")
    p = run([swift_bin(), "build", "-c", "release", "--product", "fether-cli"], cwd=PKG, timeout=1200)
    if p.returncode != 0:
        raise RuntimeError("fether-cli build failed:\n" + p.stdout[-3000:] + p.stderr[-3000:])
    return PKG / ".build" / "release" / "fether-cli"


def ensure_docker() -> None:
    if run(["docker", "info"], timeout=60).returncode != 0:
        log("starting dockerd")
        subprocess.Popen(["dockerd"], stdout=open(WORK / "dockerd.log", "w"), stderr=subprocess.STDOUT,
                         start_new_session=True)
        for _ in range(60):
            time.sleep(1)
            if run(["docker", "info"], timeout=30).returncode == 0:
                break
        else:
            raise RuntimeError("dockerd did not start")
    if run(["docker", "image", "inspect", TRIXIE], timeout=60).returncode != 0:
        p = run(["docker", "pull", "-q", *AMD64, TRIXIE], timeout=600)
        if p.returncode != 0:
            raise RuntimeError(f"docker pull {TRIXIE.split('@')[0]}: {p.stderr.strip()}")


class DownloadError(RuntimeError):
    """An mrclib version could not be fetched: the check could not run against it, which is not Fether's fault."""


def get_mrclib(version: str) -> Path:
    """The headers, library and probe of one mrclib version, from the work folder when they are already there."""
    d = WORK / "mrclib" / version
    for c in ["headers", "linuxx86-64"]:
        if (d / c).is_dir():
            continue
        z = d / f"{c}.zip"
        try:
            fetch(f"{MAVEN}/{version}/mrclib-cpp-{version}-{c}.zip", z)
            part = d / f"{c}.part"
            shutil.rmtree(part, ignore_errors=True)
            with zipfile.ZipFile(z) as zf:
                zf.extractall(part)
        except (RuntimeError, OSError, zipfile.BadZipFile) as e:
            raise DownloadError(str(e)) from e
        part.rename(d / c)  # only a whole folder ever has this name, so a cache is never half a download
        z.unlink()
    lib = next((d / "linuxx86-64").rglob("libMrcLib.so"))
    # The probe is rebuilt when its source changed since the cached one.
    source = HERE / "probe_robot.cpp"
    digest, stamp = hashlib.sha256(source.read_bytes()).hexdigest(), d / "probe_robot.sha256"
    if (d / "probe_robot").exists() and stamp.exists() and stamp.read_text() == digest:
        return d
    # mrclib needs glibc 2.41; link here, run in Debian trixie.
    p = run(["g++", "-std=c++20", "-O2", "-o", str(d / "probe_robot"), str(source),
             f"-I{d / 'headers'}", f"-L{lib.parent}", "-lMrcLib", "-Wl,--allow-shlib-undefined", "-lpthread"],
            timeout=300)
    if p.returncode != 0:
        raise RuntimeError(f"probe_robot build against mrclib {version} failed:\n{p.stderr[-3000:]}")
    (d / "libdir").write_text(str(lib.parent.relative_to(d)))
    stamp.write_text(digest)
    return d


def header_digest(d: Path) -> dict[str, str]:
    out = {}
    for name in ["DsComms.h", "DsComms.hpp", "DsCommsControl.h", "Console.h"]:
        f = next((d / "headers").rglob(name), None)
        if f:
            body = re.sub(r"//[^\n]*|/\*.*?\*/|#ifdef __cplusplus|#endif[^\n]*|\s+", "", f.read_text(), flags=re.S)
            out[name] = hashlib.sha256(body.encode()).hexdigest()[:16]
    return out


def api_version(d: Path) -> int | None:
    f = next((d / "headers").rglob("ApiVersion.h"), None)
    m = f and re.search(r"#define MRC_API_VERSION (\d+)", f.read_text())
    return int(m.group(1)) if m else None


# ---------------------------------------------------------------- conformance

def ports_free() -> bool:
    for port in (1110, 1740, 6810):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM if port == 1110 else socket.SOCK_STREAM)
        try:
            s.bind(("127.0.0.1", port))
        except OSError:
            return False
        finally:
            s.close()
    return True


def scenario(d: Path, cli: Path, name: str, cli_args: list[str], robot_seconds: float) -> dict:
    for _ in range(20):
        if ports_free():
            break
        time.sleep(1)
    libdir = (d / "libdir").read_text()
    cname = f"fether-probe-{os.getpid()}-{name}"
    robot = subprocess.Popen(
        ["docker", "run", "--rm", *AMD64, "--name", cname, "--network", "host", "-v", f"{d}:/m:ro",
         "-e", f"LD_LIBRARY_PATH=/m/{libdir}", TRIXIE, "/m/probe_robot", str(robot_seconds)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    # Wait for the server: the probe prints "ready" once the daemon is up.
    t0 = time.time()
    time.sleep(3)
    p = run([str(cli), "--host", "127.0.0.1", *cli_args], timeout=120)
    try:
        out, err = robot.communicate(timeout=robot_seconds + 30)
    except subprocess.TimeoutExpired:
        run(["docker", "kill", cname])
        out, err = robot.communicate()
    events, daemon = [], []
    for line in (out + "\n" + err).splitlines():
        line = line.rstrip()
        if line.startswith("{"):
            try:
                events.append(json.loads(line))
                continue
            except json.JSONDecodeError:
                pass
        if line and not DAEMON_IGNORE.search(line):
            daemon.append(line)
    return {"name": name, "events": events, "daemon": daemon, "cli": p.stdout + p.stderr,
            "cli_rc": p.returncode, "elapsed": round(time.time() - t0, 1)}


def joystick_trace(events: list[dict]) -> list[str]:
    """Distinct consecutive joystick states, timing removed."""
    trace, last = [], None
    for e in events:
        if e.get("ev") != "joysticks" or not e["sticks"]:
            continue
        s = e["sticks"][0]
        key = f"axes={s['axes'][:6]} buttons={s['buttons']:#x} avail_axes={s['axes_mask']:#x} avail_buttons={s['buttons_mask']:#x}"
        if key != last:
            trace.append(key)
            last = key
    return trace


def conformance(d: Path, cli: Path) -> dict:
    """Runs the scenarios against one mrclib. Returns hard failures, soft notes
    and the decoded trace."""
    hard, notes = [], []
    res = {}

    s = scenario(d, cli, "teleop", ["--pattern", "inputs", "--enable", "--mode", "teleop", "--seconds", "11"], 15)
    ev = s["events"]
    ready = [e for e in ev if e.get("ev") == "ready"]
    if not ready or not ready[0].get("server_ready"):
        raise RuntimeError("mrclib simulated server did not start: " + "\n".join(s["daemon"][-20:]))
    ctl = [e for e in ev if e.get("ev") == "control"]
    if not any(e["ds"] for e in ctl):
        hard.append("The daemon never registered Fether as a connected Driver Station (control packets rejected)")
    if not any(e["enabled"] and e["mode"] == 2 for e in ctl):
        hard.append("Enable in teleop did not decode (no enabled control data with mode 2)")
    desc = [e for e in ev if e.get("ev") == "descriptors" and e["count"]]
    if not desc:
        hard.append("Joystick descriptors (TCP 1740 tag 0x12) were not accepted")
    elif not desc[-1]["descriptors"][0]["gamepad"]:
        hard.append("The joystick descriptor decoded, but not as a gamepad")
    trace = joystick_trace(ev)
    if not trace:
        hard.append("No joystick data decoded (UDP tag 0x2c)")
    cli_out = s["cli"]
    if "robot replying" not in cli_out:
        hard.append("fether-cli never saw status replies (UDP 1110 robot to DS)")
    if "[robot] teleop" not in cli_out:
        hard.append("fether-cli never saw the robot report teleop enabled (status control byte)")
    if "probe tick" not in cli_out:
        hard.append("Robot prints did not reach fether-cli (TCP 1740 tag 0x0c)")
    if "probe warning" not in cli_out:
        hard.append("Robot warnings did not reach fether-cli (TCP 1740 tag 0x0b)")
    if any(e.get("estop") for e in ctl):
        hard.append("The daemon decoded an e-stop from Fether's packets")
    res["teleop_opmode"] = sorted({e["opmode"] for e in ctl})
    res["supports_opmodes"] = any(e["supports_opmodes"] for e in ctl)

    a = scenario(d, cli, "auto", ["--pattern", "zero", "--enable", "--mode", "auto", "--seconds", "3"], 7)
    if not any(e.get("ev") == "control" and e["enabled"] and e["mode"] == 1 for e in a["events"]):
        hard.append("Enable in autonomous did not decode (no enabled control data with mode 1)")

    k = scenario(d, cli, "drop", ["--pattern", "hold", "--enable", "--mode", "teleop", "--seconds", "6",
                                  "--drop-after", "2.5"], 8)
    kctl = [e for e in k["events"] if e.get("ev") == "control"]
    on = [e["t"] for e in kctl if e["enabled"] and e["watchdog"]]
    off = [e["t"] for e in kctl if on and e["t"] > on[-1] and not e["watchdog"]]
    # The daemon logs how long after the last packet it cut the motors, in ns.
    m = next((re.search(r"Watchdog timeout in daemon after (\d+)", l) for l in k["daemon"]
              if "Watchdog timeout in daemon after" in l), None)
    res["drop_cutoff_ms"] = round(int(m.group(1)) / 1e6) if m else None
    if not on:
        hard.append("Drop test: the robot never enabled")
    elif not off:
        hard.append("Drop test: the daemon's watchdog never dropped after Fether stopped sending")

    daemon = sorted({re.sub(r"\d{4,}", "N", l) for sc in (s, a, k) for l in sc["daemon"] if DAEMON_NOTES.search(l)})
    res.update(hard=hard, notes=notes, trace=trace, daemon_notes=daemon,
               descriptor=desc[-1]["descriptors"][0] if desc else None)
    return res


def compare(result: dict, expected: dict) -> list[dict]:
    """How a version decodes and behaves compared with expected_trace.json, as findings. Their texts are the keys of
    issues on GitHub (findings.finding_key): do not reword them."""
    out: list[dict] = []

    def find(level: str, text: str) -> None:
        out.append({"level": level, "text": text})

    if result["trace"] != expected["trace"]:
        diff = next((i for i, (a, b) in enumerate(zip(result["trace"], expected["trace"])) if a != b),
                    min(len(result["trace"]), len(expected["trace"])))
        got = result["trace"][diff] if diff < len(result["trace"]) else "(nothing)"
        want = expected["trace"][diff] if diff < len(expected["trace"]) else "(nothing)"
        find("break", f"Joystick decode differs from the verified version at step {diff}: "
                      f"got {got}, expected {want}")
    if result["descriptor"] != expected["descriptor"]:
        find("break", f"Joystick descriptor decodes differently: {result['descriptor']} "
                      f"(verified: {expected['descriptor']})")
    for n in sorted(set(result["daemon_notes"]) - set(expected["daemon_notes"])):
        find("change", f"New daemon message during the test: {n}")
    for n in sorted(set(expected["daemon_notes"]) - set(result["daemon_notes"])):
        find("info", f"Daemon no longer logs: {n}")
    if result["api_version"] != expected["api_version"]:
        find("info", f"mrclib API version {expected['api_version']} -> {result['api_version']}")
    changed = [h for h, x in result["headers"].items() if expected["headers"].get(h) != x]
    # DsComms.h/.hpp hold what the daemon decodes from the DS; the
    # others are the robot program's side (op-mode lists, console).
    wire = [h for h in changed if h.startswith("DsComms.")]
    if wire:
        find("info", "mrclib headers for decoded DS data changed: " + ", ".join(wire))
    if set(changed) - set(wire):
        find("info", "mrclib robot-side headers changed: " + ", ".join(sorted(set(changed) - set(wire))))
    if result["teleop_opmode"] != expected["teleop_opmode"] or result["supports_opmodes"] != expected["supports_opmodes"]:
        find("change", f"Op-mode handling changed: opmode {result['teleop_opmode']} "
                       f"(verified {expected['teleop_opmode']}), supports_opmodes {result['supports_opmodes']}")
    c, e = result["drop_cutoff_ms"], expected["drop_cutoff_ms"]
    if c is None:
        find("change", "The daemon no longer logs its watchdog cut-off; motor cut-off timing unverified")
    elif e is not None and c > e + 50:
        find("change", f"Daemon watchdog cut the motors {c} ms after the last packet (verified {e} ms)")
    return out


def for_version(found: list[dict], version: str, newest: str, allowed: list[dict]) -> list[dict]:
    """A version's findings, as they are reported. allowed is its list in expected_diffs.json: a finding with exactly
    that level and text (measured times aside) becomes info. On the newest version a finding keeps its plain text, so
    it keeps the key its issue already has; on any other supported version the text, and so the key, names it."""
    out = []
    for f in found:
        why = next((a["reason"] for a in allowed if a["level"] == f["level"] and steady(a["text"]) == steady(f["text"])), None)
        if why is not None and f["level"] in ("break", "change"):
            f = {"level": "info", "text": f"Expected on mrclib {version} ({why}): {f['text']}"}
        elif version != newest:
            if f["level"] == "info":
                continue  # how an old version differs is known: only its problems matter
            f = {**f, "text": f"On mrclib {version}: {f['text']}"}
        out.append({**f, "mrclib": version})
    return out


def test_version(version: str, newest: str, cli: Path, expected: dict | None, allowed: list[dict]) -> tuple[dict | None, list[dict], float]:
    """(result, findings, seconds) of the conformance run against one mrclib version."""
    t0 = time.time()
    log(f"conformance against mrclib {version}")
    result, found = None, []
    try:
        d = get_mrclib(version)
        result = conformance(d, cli)
        result.update(mrclib=version, api_version=api_version(d), headers=header_digest(d))
        found = [{"level": "break", "text": h} for h in result["hard"]] + (compare(result, expected) if expected else [])
    except Exception as e:
        # An error names its version too. The newest version's wording is the one it always had.
        text = (f"Conformance test could not run: {e}" if version == newest or not isinstance(e, DownloadError)
                else f"it could not be downloaded: {e}")
        found = [{"level": "error", "text": text}]
    return result, for_version(found, version, newest, allowed), round(time.time() - t0, 1)


def versions_table(runs: list[dict]) -> str:
    return "\n".join(["### Conformance by mrclib version", "", "| mrclib | Result | Time |", "| --- | --- | --- |",
                      *(f"| {r['mrclib']}{' (newest)' if r['newest'] else ''} | {r['result']} | {r['seconds']} s |" for r in runs)])


# ---------------------------------------------------------------- main

def release_links(latest: dict, simulated: dict, robot_tested: dict, mrclib_tested: str | None) -> dict:
    def tag(repo: str, v: str) -> dict:
        return {"version": v, "url": f"{repo}/releases/tag/{v}"} if v else {"version": "", "url": ""}
    lib = mrclib_tested or latest.get("mrclib") or simulated.get("mrclib", "")
    repos = {"ds": (DS_REPO, "ds"), "systemcore": (SC_REPO, "systemcore_beta"),
             "systemcore_alpha": (SC_REPO, "systemcore_alpha"), "wpilib": (WPILIB_REPO, "wpilib")}
    out = {"mrclib": {"version": lib, "url": f"{MAVEN}/{lib}/"}}
    for name, (repo, key) in repos.items():
        # What was tested: the newest release, or the last one known when the newest could not be read.
        fallback = simulated.get(key, "") if name in ("ds", "systemcore") else ""
        out[name] = tag(repo, latest.get(key) or fallback)
        out[f"{name}_simulated"] = tag(repo, simulated.get(key, ""))
        out[f"{name}_robot_tested"] = tag(repo, robot_tested.get(key, ""))
    return out


def reference(latest: dict, simulated: dict, robot_tested: dict, mrclib_tested: str | None) -> tuple[dict, str]:
    """Links to the releases under test, and the same as a Markdown block for PR and issue bodies."""
    L = release_links(latest, simulated, robot_tested, mrclib_tested)
    link = lambda x: f"[{x['version']}]({x['url']})" if x["version"] else "none"
    row = lambda title, k: f"| {title} | {link(L[k])} | {link(L[f'{k}_simulated'])} | {link(L[f'{k}_robot_tested'])} |"
    md = "\n".join([
        "### Tested with",
        "",
        "| | Tested now, simulated | Last simulated pass | Confirmed on a robot |",
        "| --- | --- | --- | --- |",
        row("Driver Station", "ds"),
        row("Systemcore image", "systemcore"),
        f"| mrclib (simulated daemon) | {link(L['mrclib'])} | {simulated.get('mrclib', '')} | {robot_tested.get('mrclib', '')} |",
    ])
    return L, md


def load_versions(state: dict, baseline: dict) -> tuple[dict, dict]:
    """(simulated, robot_tested). simulated: the newest versions a green run passed with, carried by the published
    status, which had only "verified" for it before. robot_tested: baseline.json alone, whatever the state says.
    A state may predate a version (WPILib was added later): the baseline fills the gap."""
    simulated = {**baseline["simulated"], **(state.get("simulated") or state.get("verified") or {})}
    return simulated, dict(baseline["robot_tested"])


def from_widget(w: dict) -> dict:
    """The Fether protocol widget's data.json as a state: its short version names
    back to tags, its history letters back to statuses."""
    def sc(v: str) -> str:
        m = re.fullmatch(r"(.+) \((\d+)\)", v.strip())
        return f"limelightosr-{m.group(1)}-{m.group(2)}" if m else v
    def lib(v: str) -> str:
        if not v:
            return v
        try:
            return next((x for x in reversed(mrclib_versions()) if x == v or x.startswith(v + "-g")), v)
        except Exception:
            return v
    def ds(v: str) -> str:
        return v if not v or v.startswith("v") else "v" + v
    names = {"g": "green", "b": "blue", "y": "yellow", "o": "orange", "r": "red", "a": "attention", "u": "unknown"}
    was = lambda k: w.get(f"{k}Simulated") or w.get(f"{k}Verified", "")  # Verified: the name before the two sets
    simulated = {"ds": ds(was("ds")), "systemcore_beta": sc(was("systemcore")), "mrclib": lib(was("mrclib"))}
    latest = {"ds": ds(w.get("ds", "")), "systemcore_beta": sc(w.get("systemcore", "")), "mrclib": lib(w.get("mrclib", ""))}
    try:  # the widget does not track alpha hardware: take its newest as simulated
        simulated["systemcore_alpha"] = latest_systemcore(ls_tags(SC_REPO), "alpha")
    except Exception:
        pass
    hist = [{"at": "", "status": names.get(h, h)} for h in (w.get("history") or [])]
    return {"simulated": {k: v for k, v in simulated.items() if v}, "latest": {k: v for k, v in latest.items() if v},
            "history": hist}

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--state", type=Path)
    ap.add_argument("--out", type=Path, default=Path("status.json"))
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--daily", action="store_true",
                    help="test the checked-out Fether code every time: FetherCore tests plus conformance")
    ap.add_argument("--mrclib")
    ap.add_argument("--record-trace", action="store_true")
    ap.add_argument("--repo", type=Path,
                    help="test the Fether code in this checkout (default: the one holding this script)")
    ap.add_argument("--accept", action="store_true",
                    help="after review: treat the latest versions as simulated, then check")
    args = ap.parse_args(argv)
    if args.repo:
        global REPO, PKG
        REPO = args.repo.resolve()
        PKG = REPO / "ios" / "Packages" / "FetherCore"
    WORK.mkdir(parents=True, exist_ok=True)

    baseline = json.loads((HERE / "baseline.json").read_text())
    state = json.loads(args.state.read_text()) if args.state else {}
    if "dsVerified" in state or "dsSimulated" in state:
        state = from_widget(state)
    simulated, robot_tested = load_versions(state, baseline)
    history = list(state.get("history") or [])
    if args.accept and state.get("latest"):
        simulated.update({k: v for k, v in state["latest"].items() if k in simulated})
    expected = json.loads((HERE / "expected_trace.json").read_text()) if (HERE / "expected_trace.json").exists() else None

    diffs = json.loads((HERE / "expected_diffs.json").read_text())["versions"]

    findings: list[dict] = []

    # Finding levels: "break" (Fether no longer works with the new release), "change" (the new release behaves
    # differently in the test and Fether should follow), "error" (the check itself could not run), "info" (context
    # only). A break or change makes the check red, and the workflow turns that yellow or orange once a fix PR clears
    # it. Errors alone make it unknown (see FIXING.md).
    def find(level: str, text: str) -> None:
        findings.append({"level": level, "text": text})

    latest: dict[str, str] = {}
    try:
        ds_tags = ls_tags(DS_REPO)
        sc_tags = ls_tags(SC_REPO)
        latest["ds"] = latest_ds(ds_tags)
        latest["systemcore_beta"] = latest_systemcore(sc_tags, "beta")
        latest["systemcore_alpha"] = latest_systemcore(sc_tags, "alpha")
        try:
            latest["wpilib"] = latest_ds(ls_tags(WPILIB_REPO))
        except Exception as e:
            log(f"wpilib tags: {e}")
        versions = mrclib_versions()
        latest["mrclib"] = args.mrclib or latest_mrclib_release(versions)
    except Exception as e:
        find("error", f"Could not read the latest release versions: {e}")

    labels = {"ds": "Driver Station", "systemcore_beta": "Systemcore image (official/beta hardware)",
              "systemcore_alpha": "Systemcore image (alpha hardware)", "mrclib": "mrclib (DS server library)"}
    new = {k: v for k, v in latest.items() if k in labels and v and v != simulated.get(k)}
    for k, v in new.items():
        findings.append({"level": "info", "text": f"New {labels[k]}: {v} (last simulated pass: {simulated.get(k)})"})

    if "systemcore_beta" in new:
        try:
            for line in systemcore_changelog_since(simulated["systemcore_beta"]):
                findings.append({"level": "info", "text": f"Systemcore changelog mentions the DS link: {line}"})
        except Exception as e:
            findings.append({"level": "info", "text": f"Could not read the Systemcore changelog: {e}"})
    if latest.get("ds") and latest.get("systemcore_beta") and year_major(latest["ds"]) != year_major(latest["systemcore_beta"]):
        findings.append({"level": "info", "text": f"Version mismatch: Systemcore {year_major(latest['systemcore_beta'])} says image, WPILib and DS "
                       f"Year.Major must match, but the newest public Driver Station is {latest['ds']}"})

    result, runs = {}, []
    if args.daily:
        args.force = True
        sha = run(["git", "-C", str(REPO), "log", "-1", "--format=%h %s"], timeout=30).stdout.strip()
        branch = run(["git", "-C", str(REPO), "rev-parse", "--abbrev-ref", "HEAD"], timeout=30).stdout.strip()
        findings.append({"level": "info", "text": f"Tested Fether {branch} at {sha[:60]}"})
        try:
            log("running FetherCore tests")
            p = run([swift_bin(), "test"], cwd=PKG, timeout=1800)
            m = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", p.stdout)
            if p.returncode != 0:
                fails = re.findall(r"error: (.*)", p.stdout + p.stderr)[:3]
                find("break", "Fether's own FetherCore tests fail: " + ("; ".join(fails) or (p.stdout + p.stderr)[-300:]))
            elif m:
                findings.append({"level": "info", "text": f"FetherCore tests pass ({m[-1][0]} tests)"})
        except Exception as e:
            find("error", f"FetherCore tests could not run: {e}")

    if new or args.force or args.record_trace:
        try:
            ensure_docker()
            cli = build_cli()
            newest = latest.get("mrclib") or simulated["mrclib"]
            # Teams stay on older images, so a fix for the newest must not break these.
            older = [] if args.record_trace else [v for v in baseline["supported_mrclib"] if v != newest]
            for v in [newest, *older]:
                got, found, seconds = test_version(v, newest, cli, None if args.record_trace else expected, diffs.get(v, []))
                findings.extend(found)
                worst = overall(found)
                runs.append({"mrclib": v, "newest": v == newest, "seconds": seconds,
                             "result": {"green": "passes", "red": "needs a fix", "unknown": "could not run"}[worst]})
                if v == newest:
                    result = got or {}
            if args.record_trace and result:
                (HERE / "expected_trace.json").write_text(json.dumps({
                    "mrclib": newest, "api_version": result["api_version"], "headers": result["headers"],
                    "trace": result["trace"], "daemon_notes": result["daemon_notes"],
                    "descriptor": result["descriptor"], "drop_cutoff_ms": result["drop_cutoff_ms"],
                    "teleop_opmode": result["teleop_opmode"], "supports_opmodes": result["supports_opmodes"],
                    "recorded": dt.date.today().isoformat()}, indent=2) + "\n")
        except Exception as e:
            find("error", f"Conformance test could not run: {e}")

    status = overall(findings)
    headline = {"green": "Fether works with the latest releases in simulation", "unknown": "The check could not run",
                "red": "Fether needs a fix for the latest release"}[status]
    if status == "green" and not new:
        headline = "No new Driver Station or Systemcore release"
    out = {
        "status": status,
        "headline": headline,
        "checked_at": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
        "latest": latest,
        # WPILib is not tested and never counts as new; on green it moves with the others, by release date.
        "simulated": simulated if status != "green" else {**simulated, **{k: latest[k] for k in [*labels, "wpilib"]
                                                                          if latest.get(k)}},
        "robot_tested": robot_tested,
        "new": new,
        "findings": findings,
        "conformance": {k: result[k] for k in ("mrclib", "api_version", "drop_cutoff_ms", "teleop_opmode",
                                               "supports_opmodes", "daemon_notes", "hard") if k in result}
        if result else None,
        "conformance_versions": runs,
    }
    out["links"], out["report_md"] = reference(latest, simulated, robot_tested, result.get("mrclib") if result else None)
    history.append({"at": out["checked_at"], "status": status, "accepted": bool(args.accept),
                    "errors": error_keys(out)})  # an error that repeats in the next run gets a fix attempt and an issue
    out["history"] = history[-30:]
    args.out.write_text(json.dumps(out, indent=2) + "\n")
    if runs and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(versions_table(runs) + "\n\n")
    print(json.dumps({"status": status, "headline": headline, "findings": len(findings)}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
