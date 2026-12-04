"""Collect license texts of the pinned Darwin build graph into the distributed notice."""
import collections
import json
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[1]
target = subprocess.check_output(["rustc", "-vV"], text=True).split("host: ")[1].splitlines()[0]
metadata = json.loads(subprocess.check_output(
    ["cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", target], cwd=root))
packages = {p["id"]: p for p in metadata["packages"]}
nodes = {p["id"]: p for p in metadata["resolve"]["nodes"]}
pending = [p["id"] for p in packages.values() if p["name"] == "everything-native"]
visited = set()
while pending:
    key = pending.pop()
    if key in visited:
        continue
    visited.add(key)
    pending.extend(d["pkg"] for d in nodes[key]["deps"] if any(k["kind"] != "dev" for k in d["dep_kinds"]))
texts = collections.defaultdict(list)
summary = []
for package in sorted((packages[k] for k in visited if packages[k]["source"]), key=lambda p: (p["name"], p["version"])):
    directory = pathlib.Path(package["manifest_path"]).parent
    label = f"{package['name']} {package['version']}"
    names = {file for file in directory.iterdir() if file.is_file() and file.name.upper().startswith(("LICENSE","COPYING","COPYRIGHT","UNLICENSE","NOTICE"))}
    if package["license_file"]:
        names.add(directory/package["license_file"])
    for sub in ["licenses", "LICENSES", "zstd/lib", "zstd", "libc", "include"]:
        where = directory/sub
        if where.is_dir():
            names.update(file for file in where.iterdir() if file.is_file() and (sub in ("licenses","LICENSES") or file.name.upper().startswith(("LICENSE","COPYING","NOTICE"))))
    upstream = root/"Resources"/"UpstreamLicenses"/package["name"]
    if not names and upstream.is_dir():
        names.update(file for file in upstream.iterdir() if file.is_file())
    if not names:
        raise SystemExit(f"No packaged license found: {label}")
    summary.append(f"{label} | {package['license']} | {package['repository'] or package['homepage'] or ''}")
    for name in sorted(names):
        content = name.read_text(errors="replace").strip()
        if content:
            texts[content].append(f"{label} ({name.name})")
parts = ["Everything · 第三方软件声明 / Third-Party Notices",
         "EverythingMac and Cardinal are distributed under the MIT license in LICENSE. Additional third-party components and their notices follow.",
         "\n".join(summary)]
for content, owners in texts.items():
    parts += ["\n".join(owners), content]
output = pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else root/"Resources"/"THIRD_PARTY_NOTICES.txt"
output.write_text("\n\n".join(parts)+"\n")
print(f"{len(summary)} packages, {len(texts)} distinct license/notice texts")
