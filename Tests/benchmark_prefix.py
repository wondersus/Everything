"""Compare two built engine libraries on the same generated EFU, through the GUI's C ABI."""
import argparse
import csv
import ctypes as C
import hashlib
import itertools
import json
import math
import multiprocessing
import os
import random
import statistics
import tempfile
from pathlib import Path

TIMED = (
    "startswith:Report-01", "folder: startswith:Kel", "folder: startswith:NotPresent",
    "startwith:source-099", "Report-01*.pdf", "Receipt-03??51.jpg", "startswith:img",
    "IMG*", "*004212*", "exact:IMG-004200.pdf", "Rep*", "source-09977*.rs",
)
EXTRA = (
    "startswith:ſo", "startswith:k", "startswith:sigmaσ", "startswith:Re\u0301",
    "startswith:文", "startswith:report*?", "startswith:sha256", "folder: exact:sha256",
    "r*.pdf", "case:abc", "folder: startswith:Photo-0", "rÉsu*", "line*", "report-new*.pdf",
)


def make_fixture(path, dense):
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["Filename", "Size", "Date Modified", "Date Created", "Attributes"])
        prefixes = ["IMG", "report", "Receipt", "project", "source", "audio", "Photo", "asset"]
        extensions = ["png", "pdf", "jpg", "rs"]
        for i in range(160_000):
            name = f"{prefixes[i % 8]}-{i:06}.{extensions[i // 8 % 4]}"
            if dense:
                name = "IMG-" + name
            writer.writerow([f"C:\\Fixtures\\set{i % 20}\\{name}", i, "", "", 32])
        for parent in ["a", "b"]:
            for name in ["Kelvin-A", "kelvin-B", "SigmaΣ", "SIGMAς", "Report-年度", "report-组",
                         "Photo-01234", "Re\u0301sume\u0301-Form", "Résumé-Form", "RESUME-form",
                         "ſong-sheet", "song-sheet", "line\nbreak", "report-new\nline.pdf", "abc.x",
                         "C++ [1]", "文档范例", "schema"]:
                writer.writerow([f"C:\\Fixtures\\{parent}\\{name}", "", "", "", 16])


class Buffer(C.Structure):
    _fields_ = [("data", C.c_void_p), ("length", C.c_size_t)]


def worker(connection, library, fixture):
    lib = C.CDLL(str(library))

    def signature(name, arguments, result):
        function = getattr(lib, name)
        function.argtypes, function.restype = arguments, result
        return function

    ptr, string, integer = C.c_void_p, C.c_char_p, C.c_uint64
    create = signature("cn_request_new", [], ptr)
    release = signature("cn_request_free", [ptr], None)
    free = signature("cn_buffer_free", [Buffer], None)
    load = signature("cn_engine_open", [string, C.POINTER(ptr)], Buffer)
    close = signature("cn_engine_close", [ptr], None)
    search = signature("cn_search_ex", [ptr, ptr, integer, string, string, C.c_bool, C.c_uint8, string], Buffer)
    rows = signature("cn_rows", [ptr, integer, C.c_size_t, C.c_size_t], Buffer)

    def unpack(buffer):
        try:
            return json.loads(C.string_at(buffer.data, buffer.length))
        finally:
            free(buffer)

    engine = ptr()
    assert unpack(load(os.fsencode(fixture), C.byref(engine)))["status"] == "ok"
    try:
        for generation in itertools.count(1):
            request = connection.recv()
            if request is None:
                break
            query, sensitive, category, directory, check_rows = request
            token = create()
            try:
                result = unpack(search(engine, token, generation, query.encode(), directory.encode(),
                                       sensitive, 0, category.encode()))
            finally:
                release(token)
            if result["status"] != "ok":
                assert check_rows, result
                connection.send(result)
            elif check_rows:
                digest = hashlib.sha256()
                for start in range(0, result["total"], 256):
                    page = unpack(rows(engine, generation, start, 256))
                    assert page["status"] == "ok", page
                    digest.update(json.dumps(page["rows"], sort_keys=True).encode())
                connection.send([result["total"], digest.hexdigest()])
            else:
                connection.send(result["search_ms"])
    finally:
        close(engine)
        connection.close()


def compare(peers, samples, timed, extra):
    def run(peer, *request):
        peer.send(request)
        return peer.recv()

    checks = 0
    cases = itertools.product(timed + extra, [False, True], ["", "folder:"], ["", "Fixtures/a"])
    for args in cases:
        before, after = [run(peer, *args, True) for peer in peers]
        assert before == after, (args, before, after)
        checks += 1
    times = [{query: [] for query in timed} for _ in peers]
    for i in range(samples + 4):
        queries = list(timed)
        random.Random(i).shuffle(queries)
        for pos, query in enumerate(queries):
            order = [0, 1] if (i + pos) % 2 == 0 else [1, 0]
            for idx in order:
                ms = run(peers[idx], query, False, "", "", False)
                if i >= 4:
                    times[idx][query].append(ms)

    def stats(series):
        return {"median_ms": statistics.median(series),
                "p95_ms": sorted(series)[math.ceil(samples * 0.95) - 1]}

    return {"differential_checks": checks, "samples_per_query_per_build": samples,
            "queries": {query: {build: stats(series[query]) for build, series in zip(["base", "new"], times)}
                        for query in timed}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--samples", default=40, type=int)
    parser.add_argument("--dense", action="store_true", help="give all 160,000 files the IMG- prefix")
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("--samples must be positive")
    os.environ["RAYON_NUM_THREADS"] = "4"
    ctx = multiprocessing.get_context("spawn")
    with tempfile.TemporaryDirectory(prefix="everything-prefix-") as temp:
        fixture = Path(temp) / "fixture.efu"
        make_fixture(fixture, args.dense)
        peers, workers = [], []
        try:
            for library in (args.baseline, args.candidate):
                peer, child = ctx.Pipe()
                process = ctx.Process(target=worker, args=(child, library.resolve(), fixture))
                process.start()
                child.close()
                peers.append(peer)
                workers.append(process)
            timed, extra = (("IMG*.pdf", "IMG*?9999.rs", "IMG*", "startswith:IMG"), ()) if args.dense else (TIMED, EXTRA)
            report = compare(peers, args.samples, timed, extra)
            print(json.dumps(report, indent=2))
        finally:
            for peer in peers:
                try:
                    peer.send(None)
                except (BrokenPipeError, EOFError):
                    pass
                peer.close()
            for process in workers:
                process.join()


if __name__ == "__main__":
    main()
