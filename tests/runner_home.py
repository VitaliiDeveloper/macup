"""Check a disposable hosted runner's profile without logging paths or changing access."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


if (sys.platform != "darwin" or os.getenv("GITHUB_ACTIONS") != "true"
        or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"):
    sys.exit("Requires a GitHub-hosted macOS runner")


def inspect_home(label, *arguments, previous=None):
    started = time.monotonic()
    home = os.environ["HOME"]
    baseline = Path(home) / "Library/Application Support/macup/storage-changes-v1.json"
    before = baseline.stat() if baseline.exists() else None
    with tempfile.TemporaryFile() as output:
        result = subprocess.run(
            [".build/release/macup", *arguments, "--json"], timeout=90,
            env=dict(HOME=home, PATH="/usr/bin:/bin:/usr/sbin:/sbin", MACUP_PATH="keep", MACUP_LANG="en"),
            stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.DEVNULL,
        )
        assert result.returncode in (0, 3) and output.tell() <= 8 * 1024 * 1024
        output.seek(0)
        reply = json.load(output)
    report = reply["storage"]
    partial = result.returncode == 3
    assert report["scope"] == home and report["incomplete"] is partial
    if label == "home":
        assert reply["failed_steps"] == int(partial) and not reply["cleanable"]
    groups = {group["group"]: group for group in report["groups"]}
    primary = groups[label]
    assert primary["scope"] == home and primary["items"] and primary["allocated_bytes"] > 0
    if partial:
        assert all("delta_bytes" not in group and "baseline_missing" not in group for group in report["groups"])
        assert (baseline.stat() if baseline.exists() else None) == before
    else:
        assert all(group["incomplete"] is False for group in report["groups"])
        if label == "children":
            assert report["private_state_excluded"] is True and baseline.stat().st_size > 0
            if previous is None:
                assert primary["baseline_missing"] is True and "delta_bytes" not in primary
            else:
                assert type(primary["delta_bytes"]) is int and primary["delta_bytes"] == primary["allocated_bytes"] - previous
    print(f"{label} exit={result.returncode} items={len(primary['items'])} seconds={time.monotonic() - started:.2f}")
    return None if partial else primary["allocated_bytes"]


try:
    inspect_home("home", "check", "--only", "check.disk", "--deep", "--skip", "clean.reports")
    scan = ("storage", "scan", os.environ["HOME"], "--changes")
    first = inspect_home("children", *scan)
    inspect_home("children", *scan, previous=first)
except Exception:
    sys.exit("Runner home check failed. Output withheld to protect private data.")
