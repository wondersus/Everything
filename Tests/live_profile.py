"""Normal application launch, live SDK, directory updates, graceful exit and offline reconciliation."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

app = Path(sys.argv[1]).resolve()
exe = app / "Contents/MacOS/Everything"
wx = app / "Contents/MacOS/wx"

with tempfile.TemporaryDirectory(prefix="wx-live-") as directory:
    base = Path(directory)
    source, profile = base/"source", base/"profile"
    source.mkdir()
    profile.mkdir()
    (profile/"full-disk-onboarding-v2").touch()
    (profile/"preferences.json").write_text(json.dumps({"root": str(source), "shortcutEnabled": False}))
    env = {**os.environ, "EVERYTHING_PROFILE": str(profile)}
    def launch():
        return subprocess.Popen([exe, "--profile", str(profile), *sys.argv[2:]],
                                env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    def stop(p):
        subprocess.run(["swift","-e","import AppKit; NSRunningApplication(processIdentifier: "+str(p.pid)+")?.terminate()"], stdout=subprocess.DEVNULL, check=True)
        p.wait(timeout=20)
    def wait(query, count):
        end=time.monotonic()+35
        while time.monotonic()<end:
            result=subprocess.run([wx,"live",query],capture_output=True,text=True,env=env,timeout=6)
            if result.returncode==0 and json.loads(result.stdout)["total"]==count: return
            time.sleep(.15)
        raise AssertionError(f"{query!r} did not reach {count}: {result.stderr[:150]} {result.stdout[:150]}")
    (source/"initial.txt").write_text("fixture")
    batch = {str(source / f'分页, "标记" {i:03}.txt') for i in range(120)}
    for path in batch:
        Path(path).touch()
    p=launch()
    try:
        wait("initial",1)
        wait("intl", 0)
        fuzzy = subprocess.check_output([wx, "live", "intl", "--fuzzy"], env=env, timeout=6)
        assert [Path(row["filename"]).name for row in json.loads(fuzzy)["results"]] == ["initial.txt"]
        assert ((profile/"search.sock").stat().st_mode & 0o777) == 0o600
        wait("分页", len(batch))
        reply = subprocess.check_output([wx, "live", "分页", "--limit", str(len(batch))],
                                        env=env, timeout=6)
        assert len(reply) > 8192 and reply.count(b"\n") == 1 and reply.endswith(b"\n")
        assert {os.path.realpath(row["filename"]) for row in json.loads(reply)["results"]} == {
            os.path.realpath(path) for path in batch
        }
        f=source/"fresh.txt";f.write_text("alpha");wait("fresh",1)
        f.rename(source/"renamed.txt");wait("fresh",0);wait("renamed",1)
        (source/"renamed.txt").unlink();wait("renamed",0)
        stop(p)
        assert (profile/"everything-mac.db").exists()
        (source/"while-closed.md").write_text("journal")
        p=launch(); wait("while-closed",1);wait("renamed",0)
        stop(p)
    finally:
        if p.poll() is None: p.terminate();p.wait(timeout=10)
    print("PASS • isolated profile, normal initial scan, local SDK, create/rename/delete, checkpoint, restart and offline reconciliation")
