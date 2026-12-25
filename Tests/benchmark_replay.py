"""Compare two compatible Everything libraries on one synthetic fixture at a time.

The 1.0.5 comparison matrix exercises ordered, stateful typing sequences. Use
only locally built or otherwise trusted libraries. Never use a live profile.
"""
import argparse
import ctypes as C
import hashlib
import json
import math
import multiprocessing as mp
import os
from pathlib import Path
import statistics
import time


def matrix(efu):
    main = {
        "single": ("coding",), "path": ("desktop/coding/taoan",),
        "word": ("report",), "wide": ("entry",),
        "cn": ("年度",), "cn_extend": ("年度报",), "cn_back": ("年度",),
        "prefix": ("report-000",), "extend": ("report-0001",), "back": ("report-000",),
        "doc": ("report-000", "doc:"),
        "doc_exact": ("exact:report-0000005.pdf", "doc:") if efu else ("exact:report-0000000.swift", "type:code"),
        "ext": ("ext:swift",), "path_filter": ("path:taoan",), "path_folder": ("path:Coding",),
        "none": ("notfound-substring",), "empty": ("",),
    }
    extra = [
        ("Kelvin",), ("path:预算",), ("path:Demo",), ("path:Kelvin",), ("path:Example/*",),
        ("desktop/**/taoan",), ("ext:.txt",), ("ext:swift;txt",), ("path:report-000",),
        ("song",), ("Re\u0301sume\u0301",), ("文",), ("文稿",), ("文稿-0",), ("folder:",),
        ("exact:Coding",), ("startwith:cod",), ("Coding", "folder:"), ("coding", "", False, "Desktop"),
        ("coding", "", True), ("rep*000?.pdf",), ("文档", "", False, "", 2),
        ("(?i)report.*pdf", "", False, "", 4), ("file: *.txt | folder: budget",),
        ("预算",), ("预算表",), ("预算",),
    ]
    for category in ("doc:", "audio:", "pic:", "type:code", "video:", "zip:", "ext:app", "folder:"):
        for q in ("report-000", "report-0001", "report-000", "report-0*.pdf", "exact:demo.app",
                  "startswith:Re", "文稿", "预算", "年度报告"):
            extra.append((q, category))
    checks = [("relevance", args) for args in [*main.values(), *extra]]
    for key in ("automatic", "filename", "fullPath", "size", "logicalSize", "ctime", "mtime", None, "relevance"):
        for q in ("coding", "report-000", "report-0001", "report-000", "exact:report", "年度"):
            checks.append((key, (q,)))
    return main, checks


class Buffer(C.Structure):
    _fields_ = [("data", C.c_void_p), ("length", C.c_size_t)]


def worker(conn, library, fixture):
    lib = C.CDLL(str(library))

    def bind(name, params, returns=Buffer):
        fn = getattr(lib, "cn_" + name)
        fn.argtypes, fn.restype = params, returns
        return fn

    ptr, text, u64 = C.c_void_p, C.c_char_p, C.c_uint64
    free = bind("buffer_free", [Buffer], None)
    close = bind("engine_close", [ptr], None)
    new = bind("request_new", [], ptr)
    release = bind("request_free", [ptr], None)
    sort = bind("sort", [ptr, text])
    rows = bind("rows", [ptr, u64, C.c_size_t, C.c_size_t])
    search = bind("search_ex", [ptr, ptr, u64, text, text, C.c_bool, C.c_uint8, text])

    def read(buffer):
        try:
            reply = json.loads(C.string_at(buffer.data, buffer.length))
        finally:
            free(buffer)
        if reply.get("status") != "ok":
            raise ValueError(reply.get("error", reply.get("status")))
        return reply

    def execute(generation, check, query, category="", sensitive=False, directory="", flags=0):
        token = new()
        start = time.perf_counter_ns()
        try:
            result = read(search(engine, token, generation, query.encode(), directory.encode(),
                                 sensitive, flags, category.encode()))
        finally:
            release(token)
        count = result["total"]
        if result["generation"] != generation:
            raise ValueError("incorrect search generation")
        if not check:
            page = read(rows(engine, generation, 0, 128))
            if page["generation"] != generation or len(page["rows"]) != min(128, count):
                raise ValueError("incomplete first page")
            return count, result["search_and_sort_ms"], (time.perf_counter_ns() - start) / 1e6
        digest = hashlib.sha256()
        for offset in range(0, count, 256):
            page = read(rows(engine, generation, offset, 256))
            records = page["rows"]
            if page["generation"] != generation or len(records) != min(256, count - offset):
                raise ValueError("incorrect page bounds or generation")
            if any(row["index"] != offset + i for i, row in enumerate(records)):
                raise ValueError("non-consecutive positions")
            digest.update(json.dumps(records, sort_keys=True, separators=(",", ":")).encode())
        return count, result["highlights"], digest.hexdigest()

    engine = ptr()
    try:
        read(bind("configure_local_folders", [C.c_bool])(False))
        read(bind("engine_open", [text, C.POINTER(ptr)])(os.fsencode(fixture), C.byref(engine)))
        previous = object()
        generation = 0
        while True:
            task = conn.recv()
            if task is None:
                return
            key, args, check = task
            if key != previous:
                state = {"key": key, "direction": "desc"} if key else None
                read(sort(engine, json.dumps(state).encode()))
                previous = key
            generation += 1
            conn.send(("ok", execute(generation, check, *args)))
    except Exception as exc:
        conn.send(("error", str(exc)))
    finally:
        if engine:
            close(engine)
        conn.close()


def run(args, fixture):
    ctx = mp.get_context("spawn")
    peers = []
    workers = []
    main, checks = matrix(fixture.suffix.lower() == ".efu")

    def request(peer, order, query, check):
        peer.send((order, query, check))
        if not peer.poll(120):
            raise TimeoutError("Engine took more than 120 seconds")
        status, result = peer.recv()
        if status != "ok":
            raise ValueError((fixture.name, order, query, result))
        return result

    try:
        for library in (args.baseline, args.candidate):
            parent, child = ctx.Pipe()
            process = ctx.Process(target=worker, args=(child, library.resolve(strict=True), fixture))
            process.start()
            child.close()
            peers.append(parent)
            workers.append(process)
        expected_hits = {}
        for order, case in checks:
            a, b = [request(p, order, case, True) for p in peers]
            if a != b:
                raise ValueError(("ordered result mismatch", fixture.name, order, case, a, b))
            if order == "relevance":
                expected_hits.setdefault(case, a[0])
        report = {"fixture": fixture.name, "checks": len(checks), "rounds": args.rounds}
        if not args.rounds:
            return report
        measurements = {key: [[], []] for key in main}
        for i in range(2 + args.rounds):
            for name, case in main.items():
                for j in ((0, 1) if i % 2 == 0 else (1, 0)):
                    value = request(peers[j], "relevance", case, False)
                    if value[0] != expected_hits[case]:
                        build = ("baseline", "candidate")[j]
                        phase = "warmup" if i < 2 else "timed"
                        raise ValueError(("hit count mismatch", fixture.name, name, case, build,
                                          phase, i + 1 if i < 2 else i - 1,
                                          "expected", expected_hits[case], "received", value[0]))
                    if i >= 2:
                        measurements[name][j].append(value)
        def summary(samples):
            med = statistics.median
            return {"hits": samples[-1][0], "engine_p50_ms": med(x[1] for x in samples),
                    "engine_p95_ms": sorted(x[1] for x in samples)[math.ceil(len(samples) * 0.95) - 1],
                    "first_128_p50_ms": med(x[2] for x in samples)}
        report["queries"] = {name: dict(zip(("baseline", "candidate"), map(summary, pair)))
                             for name, pair in measurements.items()}
        return report
    finally:
        for p in peers:
            try:
                p.send(None)
            except (OSError, EOFError):
                pass
            p.close()
        for process in workers:
            process.join(5)
            if process.is_alive():
                process.terminate()
                process.join()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("fixtures", nargs="+", type=Path)
    parser.add_argument("--rounds", type=int, default=0, help="timed rounds after comparing all rows (default 0)")
    opts = parser.parse_args()
    if not 0 <= opts.rounds <= 10000:
        parser.error("--rounds must be in 0..10000")
    os.environ.setdefault("RAYON_NUM_THREADS", "4")
    print(json.dumps([run(opts, f.resolve(strict=True)) for f in opts.fixtures], ensure_ascii=False, indent=2))
