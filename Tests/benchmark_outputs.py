"""Compare two wx executables on local export and receipt of an identical live reply (macOS)."""
import argparse
import json
import os
from pathlib import Path
import re
import socket
import statistics
import subprocess
import tempfile
import threading
import time


def measure(binary, arguments, env):
    start = time.perf_counter()
    proc = subprocess.run(["/usr/bin/time", "-l", binary, *arguments], env=env,
                          capture_output=True, check=True)
    duration_ms = (time.perf_counter() - start) * 1000
    rss_bytes = int(re.search(rb"(\d+)\s+maximum resident set size", proc.stderr)[1])
    return proc.stdout, duration_ms, rss_bytes


def compare(binaries, arguments, env, expected=None):
    times, memory = [[], []], [[], []]
    for cycle in range(9):
        results = {}
        for side in ((0, 1) if cycle % 2 == 0 else (1, 0)):
            data, elapsed, rss = measure(binaries[side], arguments, env)
            results[side] = data
            if cycle:  # warm up both executables and the fixture before sampling
                times[side].append(elapsed)
                memory[side].append(rss)
        assert results[0] == results[1]
        if expected is not None:
            assert results[1] == expected
    return {"median_ms": list(map(statistics.median, times)),
            "median_peak_rss_bytes": list(map(statistics.median, memory))}


def serve_replies(listener, reply):
    while True:
        try:
            client, _ = listener.accept()
        except OSError:
            return
        with client, client.makefile("rb") as request:
            request.readline()
            client.sendall(reply)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    binaries = [args.baseline.resolve(), args.candidate.resolve()]
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="wx-output-") as directory:
        root = Path(directory)
        env = {**os.environ, "EVERYTHING_PROFILE": str(root), "RAYON_NUM_THREADS": "4"}
        files, index = root / "files", root / "native.db"
        files.mkdir()
        for i in range(25000):
            (files / f"照片 {i:05d}.txt").touch()
        subprocess.run([binaries[0], "--index", index, "scan", files], env=env,
                       stdout=subprocess.DEVNULL, check=True)
        report = {fmt: compare(binaries, ["--index", index, "search", "file:", "-f", fmt], env)
                  for fmt in ("txt", "json")}
        rows = [{"attributes": 32, "created": 132000000000000000, "directory": False,
                 "filename": f"/Synthetic/文稿/report-{i:05d}.txt", "modified": 132000000000000000,
                 "size": 1024} for i in range(4096)]
        reply = json.dumps({"offset": 0, "results": rows, "status": "ok", "total": len(rows)},
                           ensure_ascii=False, separators=(",", ":")).encode() + b"\n"
        with socket.socket(socket.AF_UNIX) as listener:
            listener.bind(str(root / "search.sock"))
            listener.listen()
            threading.Thread(target=serve_replies, args=(listener, reply), daemon=True).start()
            report["live"] = compare(binaries, ["live", "file:", "--limit", "4096"], env, reply)
        print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
