"""Check developer navigation and synthetic examples, optionally using a built wx."""
import argparse
import csv
import json
import os
import plistlib
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
BOOK = ROOT / "docs/handbook"
EXAMPLE = BOOK / "example.efu"
CHAPTERS = {"INDEX", "SEARCH", "BRIDGE", "MAC_APP", "WORKFLOWS", "PERFORMANCE", "DISTRIBUTION"}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    return path.read_text(encoding="utf-8")


def routes():
    guide = json.loads(read(BOOK / "routes.json"))
    version = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    check(guide["schema"] == 1 and guide["baseline"] == version, "Unexpected guide schema or baseline")
    ids = set()
    chapters = set()
    for route in guide["routes"]:
        key = route["id"]
        check(re.fullmatch("[a-z0-9]+(-[a-z0-9]+)*", key) and key not in ids, key)
        ids.add(key)
        check(route["task"].strip() and route["acceptance"].strip(), key)
        check(route["sources"] and route["tests"], key)
        chapters.add(route["chapter"])
        for name in [route["chapter"], *route["sources"], *route["tests"]]:
            entry = Path(name)
            check(not entry.is_absolute() and ".." not in entry.parts and (ROOT / entry).is_file(),
                  f"Missing or invalid file for {key}: {name}")
    check(chapters == {"docs/handbook/" + name + ".md" for name in CHAPTERS}, "Check chapter coverage")
    return len(ids)


def links():
    count = 0
    for path in BOOK.glob("*.md"):
        body = re.sub(r"(?ms)^```[^\n]*\n.*?^```[ \t]*$", "", read(path))
        for link in re.findall(r"\]\(([^)]+)\)", body):
            parts = urlsplit(link)
            if parts.scheme in {"https", "http", "mailto"}:
                continue
            target = (path.parent / unquote(parts.path)).resolve() if parts.path else path
            check(ROOT in target.parents and target.exists(), f"{path.name} → {link}")
            if parts.fragment and target.suffix == ".md":
                headings = re.findall(r"(?m)^#+ (.+)$", read(target))
                anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
                check(unquote(parts.fragment) in anchors, f"Missing heading: {path.name} → {link}")
            count += 1
    return count


def examples():
    with EXAMPLE.open(encoding="utf-8", newline="") as stream:
        rows = list(csv.reader(stream, strict=True))
    check(rows[0] == ["Filename", "Size", "Date Modified", "Date Created", "Attributes"], "EFU columns")
    check(len(rows) == 11 and all(len(row) == 5 for row in rows[1:]), "EFU shape")
    check(all(row[0].startswith("C:\\Demo\\") for row in rows[1:]), "Use only synthetic paths")
    check(sorted(r[1] for r in rows if r[0].endswith(".pdf")) == ["", "0", "2048"], "PDF sizes")
    raw = read(BOOK / "data/1.0.5.json")
    check(not re.search(r"/Users/|/home/|/var/folders/|file://", raw), "Remove machine paths")
    data = json.loads(raw)
    check((data["baseline"], data["candidate"]) == ("1.0.4", "1.0.5"), "Historical versions")
    for source in ("sample.db", "catalog.efu"):
        queries = data["search"][source]
        check(len(queries) == 17 and all(len(v) == len(data["search_columns"]) for v in queries.values()),
              f"{source} queries")
        for side in ("old", "new"):
            series = data["memory"][source][side]
            check(len(series) == 5 and all(len(v) == len(data["memory_columns"]) for v in series),
                  f"{source} samples")
    for side in ("old", "new", "foreground"):
        report = data["windows"][side]
        check(len(report["samples"]) == 80 and len(report["typingSamples"]) == 40
              and len(report["scrollDrawIntervalsMS"]) == 178, f"{side} window samples")


def real_queries(wx):
    with tempfile.TemporaryDirectory(prefix="everything-guide-") as temp:
        (Path(temp) / "preferences.json").write_text('{"localSearchEnabled":false}', encoding="utf-8")
        env = dict(os.environ, EVERYTHING_PROFILE=temp)

        def run(query, *flags):
            return subprocess.check_output([str(wx.resolve()), "-i", str(EXAMPLE), "search", query, *flags],
                                           env=env, encoding="utf-8", timeout=20)

        for query, expected in [("folder: exact:Coding", 1), ("desktop/coding/taoan", 1),
                                ("ext:pdf", 3), ("size:0 ext:pdf", 1), ("年度", 1), ("ext:swift;md", 2)]:
            check(int(run(query, "--count")) == expected, f"Unexpected count for {query}")
        rows = json.loads(run("coding", "--sort", "relevance", "-f", "json"))
        check(len(rows) == 4 and rows[0]["directory"] and rows[0]["filename"] == r"C:\Demo\Desktop\Coding",
              "Unexpected relevance order")
        check(int(run("cdng", "--count")) == 0, "Ordinary search unexpectedly skipped letters")
        check(int(run("folder: cdng", "--fuzzy", "--count")) == 3, "Fuzzy folder search")
        check(int(run('"cdng"', "--fuzzy", "--count")) == 0, "Quoted text should stay contiguous")
        print("wx: 10 synthetic searches passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wx", type=Path, help="path to a locally built wx")
    args = parser.parse_args()
    examples()
    print(f"Handbook: {routes()} routes, {links()} local links, fixture and historical data passed")
    if args.wx:
        real_queries(args.wx)
