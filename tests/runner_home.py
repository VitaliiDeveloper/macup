"""Check a disposable hosted runner's profile without logging paths or changing access."""

import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time


if (sys.platform != "darwin" or os.getenv("GITHUB_ACTIONS") != "true"
        or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"):
    sys.exit("Requires a GitHub-hosted macOS runner")


def baseline_bytes(path):
    # macOS system Python 3.9 lacks these Darwin constants.
    no_links = getattr(os, "O_NOFOLLOW_ANY", 0x20000000)
    dataless = getattr(stat, "SF_DATALESS", 0x40000000)
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NONBLOCK | no_links)
    except FileNotFoundError:
        return None
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(descriptor)
        assert info.st_mode == stat.S_IFREG | 0o600 and info.st_uid == os.getuid() and info.st_nlink == 1
        assert not info.st_flags & dataless and 0 < info.st_size <= 128 * 1024
        contents = stream.read(info.st_size)
        assert len(contents) == info.st_size
        return contents


def inspect_home(label, *arguments, previous=None):
    started = time.monotonic()
    home = os.environ["HOME"]
    baseline = Path(home) / "Library/Application Support/macup/storage-changes-v1.json"
    if label == "home":
        assert not os.path.lexists(baseline)
    before = baseline_bytes(baseline)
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
        assert baseline_bytes(baseline) == before
    else:
        assert all(group["incomplete"] is False for group in report["groups"])
        if label == "children":
            assert report["private_state_excluded"] is True and baseline_bytes(baseline)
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
