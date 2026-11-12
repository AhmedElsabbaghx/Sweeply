"""Kill/restart the owned fixture executable at journal boundaries; never use macOS Trash."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import tempfile
import uuid

binary = Path(sys.argv[1]).resolve()
profile = Path(__file__).with_name("write-confinement.sb").resolve()
system_temp = Path(tempfile.gettempdir()).resolve()
base = binary.parent / ("phase-two-fixtures-" + uuid.uuid4().hex)
base.mkdir()
checks = 0
failures = []
evidence = []

def command(mode, root):
    return ["/usr/bin/sandbox-exec", "-D", "FIXTURE_ROOT=" + str(root), "-D", "TEMP_ROOT=" + str(system_temp),
            "-f", str(profile), str(binary), mode, str(root)]

def run(mode, root):
    env = os.environ.copy()
    scratch = root / "tmp"
    scratch.mkdir(exist_ok=True)
    env["TMPDIR"] = str(scratch) + "/"
    result = subprocess.run(command(mode, root), env=env, capture_output=True, text=True, timeout=15)
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout.splitlines()[-1])

def records(root):
    return [json.loads(p.read_text()) for p in (root / "journal").glob("*.json")]

def assert_case(name, operation):
    global checks
    checks += 1
    root = base / ("case-" + name)
    root.mkdir()
    try:
        operation(root)
        print("PASS " + name, flush=True)
    except Exception as exc:
        failures.append({"name": name, "reason": str(exc)})
        print("FAIL " + name + ": " + str(exc), flush=True)

def kill_at(mode, root):
    env = os.environ.copy()
    scratch = root / "tmp"
    scratch.mkdir(exist_ok=True)
    env["TMPDIR"] = str(scratch) + "/"
    child = subprocess.Popen(command(mode, root), env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        deadline = time.monotonic() + 12
        while not (root / "checkpoint").exists():
            assert child.poll() is None, child.communicate(timeout=5)
            assert time.monotonic() < deadline, "checkpoint deadline exceeded"
            time.sleep(0.01)
        label = (root / "checkpoint").read_text()
        os.kill(child.pid, signal.SIGKILL)
        child.communicate(timeout=5)
        assert child.returncode == -signal.SIGKILL, child.returncode
        fresh = run("inspect", root)
        evidence.append({"mode": mode, "checkpoint": label, "exit": child.returncode, "reopened": fresh})
        return fresh["entries"]
    finally:
        if child.poll() is None:
            child.kill()
            child.communicate(timeout=5)

def check_confinement(root):
    result = run("confinement-probe", root)
    assert result == {"allowed": True, "outsideDenied": True, "outsideExists": False}, result

def before_move(root):
    entries = kill_at("before-move", root)
    assert entries[0]["status"] == "planned" and not entries[0]["canRestore"]
    assert (root / "data/first.txt").read_text() == "owned first content"
    assert not (root / "fixture-trash/first.txt").exists()

def after_move(root):
    entries = kill_at("after-move", root)
    assert entries[0]["status"] == "planned" and not entries[0]["canRestore"]
    assert not (root / "data/first.txt").exists()
    assert (root / "fixture-trash/first.txt").read_text() == "owned first content"

def after_moved_record(root):
    entries = kill_at("after-moved-record", root)
    assert entries[0]["status"] == "moved" and entries[0]["canRestore"]
    (root / "state.json").write_text(json.dumps({"id": entries[0]["id"]}))
    result = run("restore-existing", root)
    assert result["restored"] and result["warning"] == "", result
    assert (root / "data/first.txt").read_text() == "owned first content"
    assert not (root / "fixture-trash/first.txt").exists()
    again = run("restore-existing", root)
    assert not again["restored"], again

def restore_before(root):
    entries = kill_at("restore-before-move", root)
    assert entries[0]["status"] == "restoring" and not entries[0]["canRestore"]
    assert entries[0]["restoreSource"] == str(root / "fixture-trash/first.txt")
    assert entries[0]["restoreDestination"] == str(root / "data/first.txt")
    assert (root / "fixture-trash/first.txt").read_text() == "owned first content"
    assert not (root / "data/first.txt").exists()
    assert not run("restore-existing", root)["restored"]

def restore_after(root):
    entries = kill_at("restore-after-move", root)
    assert entries[0]["status"] == "restoring" and not entries[0]["canRestore"]
    assert entries[0]["restoreSource"] == str(root / "fixture-trash/first.txt")
    assert entries[0]["restoreDestination"] == str(root / "data/first.txt")
    assert (root / "data/first.txt").read_text() == "owned first content"
    assert not (root / "fixture-trash/first.txt").exists()
    assert not run("restore-existing", root)["restored"]

def batch(root):
    entries = kill_at("batch-second-planned", root)
    by_name = {Path(e["source"]).name: e for e in entries}
    assert by_name["first.txt"]["status"] == "moved"
    assert by_name["second.txt"]["status"] == "planned"
    assert (root / "data/second.txt").read_text() == "owned second content"
    assert (root / "fixture-trash/first.txt").read_text() == "owned first content"

def normal_conflict(root):
    result = run("normal-conflict", root)
    restored = Path(result["destination"])
    assert restored.is_relative_to(root) and restored.name == "first (restored 1).txt"
    assert restored.read_text() == "owned first content"
    assert (root / "data/first.txt").read_text() == "keep concurrent original"
    assert result["entries"][0]["status"] == "restored" and result["warning"] == ""

def unknown_destination(root):
    result = run("unknown-destination", root)
    assert result["moved"] == 0 and result["entries"][0]["status"] == "planned"
    assert not result["entries"][0]["canRestore"]
    assert (root / "fixture-trash/first.txt").exists()

def permission_refusal(root):
    result = run("permission-refusal", root)
    assert result["moved"] == 0 and result["pending"] == 1 and result["entries"][0]["status"] == "failed"
    assert (root / "data/first.txt").exists()

def corrupt_history(root):
    history = root / "journal"
    history.mkdir()
    bad = history / (str(uuid.uuid4()) + ".json")
    bad.write_text("owned corrupt fixture")
    assert run("inspect", root)["entries"] == []
    assert bad.read_text() == "owned corrupt fixture"

for name, fn in [
    ("write-confinement", check_confinement),
    ("kill-before-move", before_move), ("kill-after-move", after_move),
    ("kill-after-durable-move-and-restart", after_moved_record),
    ("kill-before-restore-move", restore_before), ("kill-after-restore-move", restore_after),
    ("kill-during-batch", batch), ("normal-conflict-restore", normal_conflict),
    ("unknown-trash-destination", unknown_destination), ("permission-error-without-chmod", permission_refusal),
    ("corrupt-history-restart", corrupt_history),
]:
    assert_case(name, fn)

(base / "evidence.json").write_text(json.dumps({"checks": checks, "failures": failures, "process_deaths": evidence}, indent=2))
print(str(checks) + " checks, " + str(len(failures)) + " failures")
print("Recovery evidence: " + str(base / "evidence.json"))
sys.exit(1 if failures else 0)
