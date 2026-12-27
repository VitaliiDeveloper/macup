"""Black-box storage checks for the binary selected by tests/run.sh."""

import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import sys
import time


os.umask(0o077)
work = Path(sys.argv[1]).resolve()
tools = work / "storage-bin"
home = work / "storage-home"
library = home / "Library"
state = library / "Application Support/macup"
history = state / "history.csv"
logs = library / "Logs/macup"
downloads = home / "Downloads"
trash = home / ".Trash"
apps = home / "Applications"
system = work / "storage-system"
temp = work / "storage-tmp"
home.mkdir(mode=0o700)
for directory in (downloads, trash, apps, system, temp):
    directory.mkdir(mode=0o700)

# Only the wrapper's dirname and the fixture measurement use real tools.
for name in ("dirname", "du"):
    (tools / name).symlink_to("/usr/bin/" + name)
processes = temp / "processes"
processes.write_text("/sbin/launchd\n")
probe = tools / "ps"
probe.write_text('''#!/bin/sh
[ "$*" = "-Aww -o comm=" ] || exit 1
for staged in "$MACUP_APPS"/macup-recovery-*/Canvas.app; do
    [ -d "$staged" ] || continue
    if [ -f "$TMPDIR/block-restore" ]; then
        set -C
        echo replacement > "$MACUP_APPS/Canvas.app"
    elif [ -f "$TMPDIR/pause" ]; then
        : > "$TMPDIR/staged"
        while [ -f "$TMPDIR/pause" ]; do /bin/sleep 0.02; done
    fi
done
exec /bin/cat "$TMPDIR/processes"
''')
probe.chmod(0o700)
wrapper = Path("tests/macup_run").resolve()
env = dict(HOME=str(home), TMPDIR=str(temp), PATH=str(tools), MACUP_PATH="keep",
           MACUP_APPS=str(apps), MACUP_SYSLIB=str(system), MACUP_LANG="en", MACUP_BY="app",
           MACUP_BIN=str(Path(os.environ["MACUP_BIN"]).resolve()))


def run(*args, status=0, refusal=None):
    result = subprocess.run([wrapper, *args], env=env, cwd=home, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=30, start_new_session=True)
    if args[:2] == ("storage", "trash") and args[2] != "--file":
        assert args[2] not in result.stderr + result.stdout
    assert result.returncode == status, (args[:2], result.returncode, result.stderr)
    if refusal:
        assert result.stdout == ('{"selections":[]}\n' if "--json" in args else "")
        assert len(result.stderr.splitlines()) == 1
        assert "app_refused" in result.stderr and refusal in result.stderr
        if str(work) not in refusal:
            assert str(work) not in result.stderr
    return result.stdout


def storage(*args, status=0):
    return json.loads(run("storage", *args, "--json", status=status))


def paths(group):
    return [Path(item["path"]) for item in group["items"]]


def groups(report):
    return {group["group"]: group for group in report["groups"]}


def events(*args, status=0):
    lines = [json.loads(line) for line in run(*args, "--json", "--events", status=status).splitlines()]
    assert lines[0]["event"] == "start" and lines[-1]["event"] == "result"
    assert all(line["event"] not in ("result", "stopped", "refused") and "storage" not in line
               for line in lines[:-1])
    return lines[-1]


private = downloads / "private"
sibling = downloads / "private2"
private.mkdir()
sibling.mkdir()
secret = private / "excluded-secret.dmg"
secret.write_bytes(b"fixture")
hidden = private / "hidden-large.pkg"
with hidden.open("wb") as stream:
    stream.truncate(2**30 + 2)
link = downloads / "linked"
link.symlink_to(private)
original = downloads / "a"
copy = downloads / "a copy"
other = downloads / "other"
original.write_bytes(b"fixture")
copy.write_bytes(b"fixture")
other.write_bytes(b"another")
os.link(original, downloads / "alias")
archive = sibling / " name 雪\tline\n.zip"
archive.write_bytes(b"archive-data")
installer = downloads / "large-installer.dmg"
with installer.open("wb") as stream:
    stream.truncate(2**30 + 1)
os.utime(installer, (1700000000, 1700000000))
exclude = ("--exclude-dir", private)
check = ("check", "--only", "clean.trash,clean.quicklook", "--skip", "clean.quicklook")
control = trash / "control"
control.write_bytes(os.urandom(1024 * 1024))

# A denied subtree must affect only explicit scans.
private.chmod(0o100)  # Exclusion validation needs search access, enumeration needs read access.
try:
    for folder in (private, downloads / "Missing", downloads / "PRIVATE2", link, original):
        for verb in ("scan", "duplicates"):
            text = run("storage", verb, folder, status=3)
            assert "Folder not found or not accessible." in text
            assert "Immediate contents" not in text and "No duplicate groups" not in text and "logical" not in text
    text = run("storage", "scan", downloads, status=3)
    assert "Some items could not be measured." in text and installer.name in text
    assert "Folder not found" not in text
    plain = json.loads(run(*check, "--json"))
    streamed = events(*check)
    for result in (plain, streamed):
        assert result["schema"] == 1 and "storage" not in result and result["failed_steps"] == 0
        assert [item["task"] for item in result["cleanable"]] == ["clean.trash"]
        assert installer.name not in Path(result["report"]).read_text()
    assert "event" not in plain and "health" not in plain
    assert "Deep scan" not in run(*check, "--no-color")
    partial = events(*check, "--deep", status=3)
    assert partial["schema"] == 1 and partial["failed_steps"] == 1 and partial["storage"]["incomplete"]
    assert [group["group"] for group in partial["storage"]["groups"] if group["incomplete"]] == [
        "home", "old_downloads", "large_files"]
    deep = json.loads(run(*check, "--deep", *exclude, "--json"))
    final = events(*check, "--deep", *exclude)
    for result in (deep, final):
        report = result["storage"]
        assert result["schema"] == 1 and report["scope"] == str(home) and not report["incomplete"]
        assert list(groups(report)) == ["home", "application_support", "old_downloads", "large_files", "project_artifacts"]
        assert paths(groups(report)["large_files"]) == paths(groups(report)["old_downloads"]) == [installer]
        assert hidden.name not in json.dumps(result) and hidden.name not in Path(result["report"]).read_text()
        assert [item["key"] for item in result["cleanable"]] == [plain["cleanable"][0]["key"]]
    assert groups(deep["storage"])["large_files"] == groups(final["storage"])["large_files"]
    assert "check+deep" in run("--deep", *check[1:], *exclude, "--no-color")
finally:
    private.chmod(0o700)
assert installer.name not in history.read_text() and hidden.name not in history.read_text()
assert not (state / "lock").exists()
print("PASS ordinary and deep checks, task filters, schema 1 and final-only storage events")

before = history.read_bytes()
reports = set(logs.iterdir())
for args in [
    ("check", *exclude, *check[1:]),
    ("check", "storage", "scan", downloads, *check[1:]), ("storage", "scan", downloads, "check"),
    ("storage", "scan", downloads, "--only", "clean.trash"), ("storage", "scan", downloads, "--json", "--events"),
    ("storage", "duplicates", downloads, "--changes"), ("storage", "scan", "relative"),
    ("storage", "scan", downloads, "--exclude-dir", link), ("storage", "review", downloads),
    ("storage", "apps", "--pick", "clean.trash:1"), ("storage", "trash", "--file", copy),
]:
    run(*args, status=2)
rejected = json.loads(run(*check, "--deep", "--exclude-dir", link, "--json", "--events", status=2))
assert rejected["event"] == "refused" and rejected["code"] == "bad_argument"
assert history.read_bytes() == before and control.exists()
print("PASS invalid exclusions, mixed commands and unsupported options fail before work")

scan = ("scan", downloads, *exclude)
report = storage(*scan, *exclude)["storage"]
assert report["scope"] == str(downloads) and not report["incomplete"]
assert hidden.name not in json.dumps(report) and secret.name not in json.dumps(report)
found = groups(report)
assert list(found) == ["children", "large_files", "old_downloads", "installers", "archives"]
assert all(paths(found[name]) == [installer] for name in ("large_files", "old_downloads", "installers"))
assert paths(found["archives"]) == [archive]
assert found["large_files"]["items"][0]["modified"] == 1700000000
assert report["matched_logical_bytes"] == sum(path.stat().st_size for path in (installer, archive))
assert report["matched_allocated_bytes"] == sum(path.stat().st_blocks * 512 for path in (installer, archive))
children = found["children"]
assert children["logical_bytes"] == report["matched_logical_bytes"] + 3 * 7
assert len(paths(children)) == 5 and sibling in paths(children) and link not in paths(children)
assert all("key" not in item and "token" not in item for group in found.values() for item in group["items"])
assert all(not group["items"] for group in storage("scan", private, *exclude)["storage"]["groups"])
assert "Folder not found" not in run("storage", "scan", private, *exclude)
assert storage("scan", home / "missing", status=3)["storage"]["incomplete"]
for name, reason in (("Offline.icloud", "Skipped cloud"), ("Demo.app", "Skipped packages")):
    folder = temp / name
    folder.mkdir()
    text = run("storage", "scan", folder, "--changes", status=3)
    assert reason in text and "Folder not found" not in text and "Immediate contents" not in text
    assert "No previous measurement" not in text
assert "1.0 GiB logical" in run("storage", *scan)
assert "Папку не знайдено" in run("--lang", "uk", "storage", "scan", link, status=3)
assert "Папка не найдена" in run("--lang", "ru", "storage", "duplicates", link, status=3)
for language, heading in (("en", "Files over 1 GiB"), ("uk", "Файли понад 1 ГіБ"), ("ru", "Файлы больше 1 ГиБ")):
    output = run("storage", *scan, "--no-color", "--lang", language)
    assert heading in output
    assert installer.name in output and secret.name not in output and "\x1b" not in output
    assert "雪\\tline\\n.zip" in output

many = home / "many"
many.mkdir()
for index in range(101):
    (many / str(index)).write_bytes(b"x")
capped = groups(storage("scan", many)["storage"])["children"]
assert capped["truncated"] and len(capped["items"]) == 100 and capped["logical_bytes"] == 101
assert paths(capped) == sorted(many.iterdir(), key=lambda path: (-path.stat().st_blocks, path.name))[:100]

duplicates = ("duplicates", downloads, *exclude)
matches = storage(*duplicates)["storage"]
assert not matches["incomplete"]
pair, = matches["groups"]
assert pair["group"] == "duplicates" and pair["logical_bytes"] == 14
assert set(paths(pair)) in ({copy, original}, {copy, downloads / "alias"})
assert all("key" not in item and "token" not in item for item in pair["items"])
other.chmod(0)
try:
    partial = storage(*duplicates, status=3)["storage"]
    assert partial["incomplete"] and partial["groups"] == [pair]
    assert "Exact duplicates  14 B logical" in run("storage", *duplicates, status=3)
finally:
    other.chmod(0o600)
assert copy.read_bytes() == original.read_bytes() == secret.read_bytes() == b"fixture"
assert other.read_bytes() == b"another" and archive.read_bytes() == b"archive-data"
print("PASS scope, exclusions, unique filter totals, hard links and partial duplicate results")

baseline = state / "storage-changes-v1.json"
assert not baseline.exists()
changes = (*scan, "--changes")
initial = storage(*changes)["storage"]
assert initial["private_state_excluded"] and all(group["baseline_missing"] for group in initial["groups"])
assert not baseline.stat().st_mode & 0o077
saved = baseline.read_bytes()
assert b"Downloads" not in saved and b"installer" not in saved and str(home).encode() not in saved
growth = downloads / "new.pkg"
growth.write_bytes(os.urandom(16384))
size = growth.stat().st_blocks * 512
sibling.chmod(0)
try:
    partial = storage(*changes, status=3)["storage"]
    assert partial["incomplete"] and all("delta_bytes" not in group for group in partial["groups"])
    assert baseline.read_bytes() == saved
finally:
    sibling.chmod(0o700)
assert groups(storage(*changes)["storage"])["installers"]["delta_bytes"] == size > 0
growth.unlink()
assert groups(storage(*changes)["storage"])["installers"]["delta_bytes"] == -size
text = run("storage", *changes, "--no-color")
assert "Skipped the private macup state folder." in text and "Change in allocated space: 0 B" in text
assert groups(storage(*changes, "--exclude-dir", sibling)["storage"])["children"]["baseline_missing"]
saved = baseline.read_bytes()
baseline.chmod(0o644)
try:
    for failed_scan, measured_child in ((changes, sibling), (("scan", home, *exclude, "--changes"), downloads)):
        failed = storage(*failed_scan, status=3)["storage"]
        assert failed["incomplete"] and failed.get("private_state_excluded") is True
        assert measured_child in paths(groups(failed)["children"])
        assert all("delta_bytes" not in group and "baseline_missing" not in group for group in failed["groups"])
        text = run("storage", *failed_scan, "--no-color", status=3)
        assert "Storage scan is incomplete." in text and "Skipped the private macup state folder." in text
        assert "Change in allocated space:" not in text and "No previous measurement." not in text
        assert "Folder not found" not in text and measured_child.name in text

    excluded = storage(*changes, "--exclude-dir", downloads)["storage"]
    assert not excluded["incomplete"] and "private_state_excluded" not in excluded
    assert all(not group["items"] for group in excluded["groups"])
    assert baseline.read_bytes() == saved and baseline.stat().st_mode & 0o777 == 0o644
finally:
    baseline.chmod(0o600)

state.chmod(0o777)
try:
    unmeasured = storage("scan", home, "--changes", status=3)["storage"]
    assert unmeasured["incomplete"] and "private_state_excluded" not in unmeasured and not unmeasured["groups"]
    text = run("storage", "scan", home, "--changes", "--no-color", status=3)
    assert "Storage scan is incomplete." in text and "Skipped the private macup state folder." not in text
    assert "Folder not found" not in text
finally:
    state.chmod(0o700)
assert storage(*scan)["storage"] == report and baseline.read_bytes() == saved
print("PASS changes, signed byte deltas, different exclusions and failed persistence")


def selections(*args):
    return [(Path(item["path"]), item["token"]) for item in storage(*args)["selections"]]


def restore(path, outcome, name=None):
    destination = trash / (name or path.name)
    assert outcome == dict(path=str(path), result="trashed", destination=str(destination))
    assert not os.path.lexists(path) and destination.exists()
    destination.rename(path)


review = ("review", downloads, *exclude, "--file", copy)
assert storage(*review, "--file", secret, status=3) == {"selections": []}
assert storage(*review, "--file", original, status=3) == {"selections": []}
selected = selections(*review, "--file", other)
assert [path for path, _ in selected] == [copy, other] and copy.exists()
copy_token, other_token = [token for _, token in selected]
assert not run("storage", "trash", copy_token, "--token", "clean", "--json", status=2)
assert copy.exists() and not (trash / copy.name).exists()
other.unlink()
other.write_bytes(b"changed")
moved, refused = storage("trash", copy_token, "--token", other_token, status=3)["outcomes"]
assert refused == dict(path=str(other), result="refused", reason="changed") and other.read_bytes() == b"changed"
restore(copy, moved)
assert copy.read_bytes() == original.read_bytes() == b"fixture"
(_, token), = selections(*review)
trash.rename(home / "aside")
try:
    refused, = storage("trash", token, status=3)["outcomes"]
    assert refused["reason"] == "trash_unavailable" and copy.read_bytes() == b"fixture"
finally:
    (home / "aside").rename(trash)
print("PASS explicit review, independent outcomes, changed files, missing Trash and manual restore")

second_archive = downloads / archive.name
second_archive.write_bytes(b"second")
occupied = trash / archive.name
occupied.write_bytes(b"keep")
dangling = trash / f"{archive.stem} 2.zip"
dangling.symlink_to(trash / "missing")
(_, first_token), (_, second_token) = selections("review", downloads, "--file", archive, "--file", second_archive)
first, second = storage("trash", first_token, "--token", second_token)["outcomes"]
restore(archive, first, f"{archive.stem} 3.zip")
restore(second_archive, second, f"{archive.stem} 4.zip")
assert archive.read_bytes() == b"archive-data" and second_archive.read_bytes() == b"second"
assert occupied.read_bytes() == b"keep" and dangling.is_symlink()
print("PASS numbered Trash destinations and restore for two files with the same name")

app = apps / "Canvas.app"
studio_app = apps / "Studio.app"
system_apps = work / "Applications"
system_apps.mkdir()
env["MACUP_APPS"] = ":"
missing_roots = storage("apps", status=3)
assert missing_roots["incomplete_reason"] == "no_roots" and "incomplete_path" not in missing_roots
env["MACUP_APPS"] = f"{system_apps}:{apps}"
safari = work / "System/Cryptexes/App/System/Applications/Safari.app"
cache = library / "Caches/com.example.canvas"
shared = library / "Group Containers/group.com.example.shared"
for bundle, identifier in ((app, "com.example.canvas"), (studio_app, "com.example.studio"), (safari, "com.apple.Safari")):
    title = bundle.stem
    contents = bundle / "Contents"
    program = contents / "MacOS" / title
    program.parent.mkdir(parents=True)
    program.write_bytes(b"fixture")
    program.chmod(0o700)
    info = dict(CFBundleIdentifier=identifier, CFBundlePackageType="APPL", CFBundleExecutable=title)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
for folder in (cache, shared):
    folder.mkdir(parents=True)
    (folder / "data").write_bytes(b"keep")
inventory = storage("apps")
assert not inventory["incomplete"] and not inventory["skipped_linked_folders"] and "token" not in json.dumps(inventory)
assert "incomplete_reason" not in inventory and "incomplete_path" not in inventory
canvas, studio = inventory["apps"]
assert canvas["path"] == str(app) and studio["path"] == str(studio_app)
assert [item["path"] for item in canvas["related"] if item["selectable"]] == [str(cache)]
assert any(item["path"] == str(shared) and item["kind"] == "shared" for item in canvas["related"])
vendor_folders = [library / "Application Support" / bundle.stem for bundle in (app, studio_app)]
for folder in vendor_folders:
    folder.mkdir(mode=0)
try:
    partial = storage("apps", status=3)
    assert partial["incomplete_path"] == str(vendor_folders[0])
    assert [entry["unverified_path"] for entry in partial["apps"]] == list(map(str, vendor_folders))
    for language, warning in (("en", "Could not check the vendor folder"), ("uk", "Не вдалося перевірити папку розробника"),
                              ("ru", "Не удалось проверить папку разработчика")):
        text = run("storage", "apps", "--lang", language, status=3)
        canvas_warning, studio_warning = [text.index(f'{warning} "{folder}"') for folder in vendor_folders]
        assert text.index(f'"{app}"') < canvas_warning < text.index(f'"{studio_app}"') < studio_warning
finally:
    for folder in vendor_folders:
        folder.chmod(0o700)
        folder.rmdir()
run("storage", "review-app", app, "--related", shared, "--json", status=3, refusal="related data")
for name, reason in (("_MASReceipt", "protected"), ("Library/LaunchDaemons", "privileged service"),
                     ("Uninstaller", "vendor uninstaller")):
    marker = app / "Contents" / name
    marker.mkdir(parents=True)
    run("storage", "review-app", app, status=3, refusal=reason)
    marker.rmdir()
processes.write_text("")
assert storage("apps", status=3)["incomplete_reason"] == "processes_unavailable"
for language, reason in (("en", "Could not check which apps"), ("uk", "які програми запущені"), ("ru", "какие приложения запущены")):
    assert reason in run("storage", "apps", "--lang", language, status=3)
    run("storage", "review-app", app, "--lang", language, "--json", status=3, refusal="macup storage apps")
processes.write_text("/sbin/launchd\n")
controls = "\u009b\u202e\u2028"
invalid = apps / f'Broken\n{controls}"App".app'
invalid.mkdir()
metadata = invalid / "Contents/Info.plist"
partial = storage("apps", status=3)
assert partial["incomplete"] and partial["incomplete_path"] == str(metadata)
for language, reason in (("en", "Could not verify"), ("uk", "Не вдалося перевірити"), ("ru", "Не удалось проверить")):
    quoted = json.dumps(str(metadata), ensure_ascii=False).replace(controls, r"\u009b\u202e\u2028")
    detail = f"{reason} {quoted}."
    assert detail in run("--lang", language, "storage", "apps", "--no-color", status=3)
    run("--lang", language, "storage", "review-app", app, "--json", status=3, refusal=detail)
invalid.rmdir()
(selected_cache, cache_token), (selected_app, _) = selections("review-app", app, "--related", cache)
assert (selected_cache, selected_app) == (cache, app)
linked = system_apps / "Safari.app"
linked.symlink_to("../System/Cryptexes/App/System/Applications/Safari.app")
inventory = storage("apps")
assert not inventory["incomplete"] and inventory["skipped_linked_folders"] == [str(linked)]
assert [Path(entry["path"]) for entry in inventory["apps"]] == [app, studio_app]
assert not any(item["selectable"] for entry in inventory["apps"] for item in entry["related"])
assert f'Skipped linked folder "{linked}"' in run("storage", "apps", "--no-color")
processes.write_text(f"/{linked}/Contents/MacOS/Safari\n")
running = storage("apps", status=3)
assert running["incomplete_reason"] == "running_link" and running["incomplete_path"] == str(linked)
message = f'A running process uses the link "{linked}".'
assert message in run("storage", "apps", status=3)
run("storage", "review-app", app, "--json", status=3, refusal=message)
processes.write_text("/sbin/launchd\n")
assert storage("review-app", linked, status=3) == {"selections": []}
run("storage", "review-app", app, "--related", cache, "--json", status=3, refusal="related data")
refusal, = storage("trash", cache_token, status=3)["outcomes"]
assert refusal == dict(path=str(cache), result="refused", reason="app_refused")
(owner, token), = selections("review-app", app)
assert owner == app
moved_app, = storage("trash", token)["outcomes"]
restore(app, moved_app)
assert (app / "Contents/MacOS/Canvas").read_bytes() == b"fixture" and (cache / "data").read_bytes() == b"keep"
assert linked.is_symlink() and (safari / "Contents/MacOS/Safari").read_bytes() == b"fixture"
linked.unlink()
env["MACUP_APPS"] = str(apps)
versions = studio_app / "Contents/Frameworks/Demo.framework/Versions"
(versions / "A").mkdir(parents=True)
(versions / "Current").symlink_to("A")
assert not storage("apps")["incomplete"]
run("storage", "review-app", studio_app, "--json", status=3, refusal="contents could not be verified")
print("PASS skipped linked app, guarded data, bundle restore and framework link refusal")

(owner, token), = selections("review-app", app)
assert owner == app
processes.write_text(str(app / "Contents/MacOS/Canvas") + "\n")
for language, reason in (("en", "running"), ("uk", "програма працює"), ("ru", "приложение запущено")):
    run("--lang", language, "storage", "review-app", app, status=3, refusal=reason)
refusal, = storage("trash", token, status=3)["outcomes"]
assert refusal["reason"] == "app_refused" and app.is_dir()
processes.write_text("/sbin/launchd\n")

# Occupy the vacated name during revalidation. Neither object may be overwritten.
block = temp / "block-restore"
block.touch()
failure, = storage("trash", token, status=3)["outcomes"]
block.unlink()
assert failure["result"] == "failed" and failure["reason"] == "recovery_required"
staged, = apps.glob("macup-recovery-*/Canvas.app")
assert failure["destination"] == str(staged) and app.read_bytes() == b"replacement\n"
app.rename(temp / "replacement")
staged.rename(app)
staged.parent.rmdir()
assert (app / "Contents/MacOS/Canvas").read_bytes() == b"fixture"
print("PASS app ownership, intervening launch and recovery after blocked rollback")

# Signal the exact child only once the fake ps sees the staged bundle.
related = selections("review-app", app, "--related", cache)
assert [path for path, _ in related] == [cache, app]
cache_token, bundle_token = [token for _, token in related]
(_, file_token), = selections(*review)
pause = temp / "pause"
pause.touch()
with subprocess.Popen([wrapper, "storage", "trash", cache_token, "--token", bundle_token, "--token", file_token, "--json"],
                      cwd=home, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE, start_new_session=True) as child:
    try:
        try:
            deadline = time.monotonic() + 15
            while not (temp / "staged").exists():
                assert child.poll() is None and time.monotonic() < deadline, "did not reach app staging"
                time.sleep(0.01)
            child.terminate()
        finally:
            pause.unlink()
        output, errors = child.communicate(timeout=20)
    except BaseException:
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        raise
    assert child.returncode == 130, (child.returncode, errors)
moved_cache, moved_app = json.loads(output)["outcomes"]
assert copy.exists() and not (state / "lock").exists()
restore(app, moved_app)
restore(cache, moved_cache)
(_, bundle_token), = selections("review-app", app)
moved_app, = storage("trash", bundle_token)["outcomes"]
assert cache.exists()
restore(app, moved_app)
assert (shared / "data").read_bytes() == (cache / "data").read_bytes() == b"keep"
assert (apps / "Studio.app").is_dir() and control.exists()
assert not list(apps.glob("macup-recovery-*"))
assert before == history.read_bytes() and reports == set(logs.iterdir())
assert not (home / "calls.log").exists()
assert events(*check)["schema"] == 1 and not (state / "lock").exists()
assert baseline.read_bytes() == saved
print("PASS SIGTERM during app move, lock reuse, explicit related data and standalone privacy")
