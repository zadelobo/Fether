"""What a finding is, shared by check.py, which makes them, and github_report.py, which tracks them."""
from __future__ import annotations

import hashlib
import json
import re

ACTION = ("break", "change", "error")  # finding levels that need something done


def problems(status: dict) -> list[dict]:
    return [f for f in status.get("findings", []) if f["level"] in ACTION]


def h12(value) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()[:12]


def steady(text: str) -> str:
    """Measured times (such as a watchdog cut-off in ms) vary a little from run to run."""
    return re.sub(r"\d+ ms", "N ms", text)


def finding_key(f: dict) -> str:
    """One problem = one finding, whatever release it is seen in. Issues on GitHub carry these keys in their markers,
    so the key of a finding must never change."""
    return h12(steady(f["text"]))


def error_keys(status: dict) -> list[str]:
    return sorted({finding_key(f) for f in status.get("findings", []) if f["level"] == "error"})


def overall(findings: list[dict]) -> str:
    """red: something about Fether needs a fix. unknown: only the check itself failed, which says nothing about
    Fether. green: neither."""
    levels = {f["level"] for f in findings}
    return "red" if levels & {"break", "change"} else "unknown" if "error" in levels else "green"
