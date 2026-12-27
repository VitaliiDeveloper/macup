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


# macOS system Python 3.9 lacks these Darwin constants.
NO_LINKS = getattr(os, "O_NOFOLLOW_ANY", 0x20000000)


def baseline_bytes(path):
    dataless = getattr(stat, "SF_DATALESS", 0x40000000)
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NONBLOCK | NO_LINKS)
    except FileNotFoundError:
        return None
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(descriptor)
        assert info.st_mode == stat.S_IFREG | 0o600 and info.st_uid == os.getuid() and info.st_nlink == 1
        assert not info.st_flags & dataless and 0 < info.st_size <= 128 * 1024
        contents = stream.read(info.st_size)
        assert len(contents) == info.st_size
        return contents


def macup_json(*arguments):
    with tempfile.TemporaryFile() as output:
        result = subprocess.run(
            [".build/release/macup", *arguments, "--json"], timeout=90,
            env=dict(HOME=os.environ["HOME"], PATH="/usr/bin:/bin:/usr/sbin:/sbin", MACUP_PATH="keep", MACUP_LANG="en"),
            stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.DEVNULL,
        )
        assert result.returncode in (0, 3) and output.tell() <= 8 * 1024 * 1024
        output.seek(0)
        return result.returncode, json.load(output)


def inspect_home(label, *arguments, previous=None):
    started = time.monotonic()
    home = os.environ["HOME"]
    baseline = Path(home) / "Library/Application Support/macup/storage-changes-v1.json"
    if label == "home":
        assert not os.path.lexists(baseline)
    before = baseline_bytes(baseline)
    status, reply = macup_json(*arguments)
    report = reply["storage"]
    partial = status == 3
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
    print(f"{label} exit={status} items={len(primary['items'])} seconds={time.monotonic() - started:.2f}")
    return None if partial else primary["allocated_bytes"]


def macup_state(home):
    snapshot = {}
    for parent in (".config", "Library/Application Support", "Library/Caches", "Library/Logs"):
        folder = home / parent / "macup"
        try:
            descriptor = os.open(folder, os.O_DIRECTORY | NO_LINKS)
        except FileNotFoundError:
            continue
        try:
            with os.scandir(descriptor) as entries:
                snapshot[parent] = {}
                for entry in entries:
                    info = entry.stat(follow_symlinks=False)
                    snapshot[parent][entry.name] = (info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
        finally:
            os.close(descriptor)
    return snapshot


def inspect_apps():
    home = Path(os.environ["HOME"])
    before = macup_state(home)
    status, report = macup_json("storage", "apps")
    assert macup_state(home) == before
    partial = status == 3
    assert report["incomplete"] is partial
    apps, links = report["apps"], report["skipped_linked_folders"]
    assert isinstance(apps, list) and isinstance(links, list)
    assert all(isinstance(link, str) and os.path.isabs(link) for link in links)
    assert "selections" not in report and "outcomes" not in report
    unidentified = sum(not app["bundle_id"] for app in apps)
    print(f"apps exit={status} incomplete={str(partial).lower()} items={len(apps)} "
          f"unidentified={unidentified} skipped_links={len(links)}")
    if partial:
        print(f"apps incomplete_path={json.dumps(report.get('incomplete_path'))}")
    assert apps and not partial and not unidentified
    roots = (Path("/Applications"), home / "Applications")
    for app in apps:
        path = Path(app["path"])
        assert ".." not in path.parts and any(root in path.parents for root in roots)
        assert path.suffix.lower() == ".app" and app["path"] not in links
        assert isinstance(app["bundle_id"], str) and "token" not in app
        os.close(os.open(path, os.O_DIRECTORY | NO_LINKS))


try:
    inspect_home("home", "check", "--only", "check.disk", "--deep", "--skip", "clean.reports")
    scan = ("storage", "scan", os.environ["HOME"], "--changes")
    first = inspect_home("children", *scan)
    inspect_home("children", *scan, previous=first)
    inspect_apps()
except Exception:
    sys.exit("Runner home check failed. Output withheld to protect private data.")
