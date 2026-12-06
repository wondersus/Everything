"""Exercise the headless directory observer, its local API, writer lock and restart."""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

wx = pathlib.Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="everything-watch-") as temp:
    root = pathlib.Path(temp)/"files"
    root.mkdir()
    profile = pathlib.Path(temp)/"profile"
    env = {**os.environ,"EVERYTHING_PROFILE":str(profile)}
    def launch(*args):
        p = subprocess.Popen([wx,"watch",*args],env=env,stdout=subprocess.PIPE,text=True)
        assert json.loads(p.stdout.readline())["local_api"]
        return p
    def wait(name,n):
        end=time.monotonic()+15
        while time.monotonic()<end:
            r=subprocess.run([wx,"live",name],env=env,capture_output=True,text=True,timeout=5)
            if r.returncode==0 and json.loads(r.stdout)["total"]==n: return
            time.sleep(.12)
        raise AssertionError(name)
    first=root/"first.md"
    first.write_text("text")
    p=launch(root)
    try:
        wait("first.md",1)
        locked=subprocess.run([wx,"scan",root],env=env,capture_output=True)
        assert locked.returncode!=0 and "另一进程" in locked.stderr.decode()
        fresh=root/"fresh.md";fresh.write_text("file");wait("fresh.md",1)
        fresh.rename(root/"renamed.md");wait("fresh.md",0);wait("renamed.md",1)
    finally:
        p.terminate();assert p.wait(timeout=12)==0
    first.unlink()
    p=launch()
    try: wait("first.md",0);wait("renamed.md",1)
    finally: p.terminate();assert p.wait(timeout=12)==0
    print("PASS • headless scan, exclusive writer, live API, rename, shutdown and offline reconciliation")
