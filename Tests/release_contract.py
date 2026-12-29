"""Check the portable release contract and the contents of an optional built app."""
import argparse
import hashlib
import pathlib
import plistlib
import re
import subprocess
import sys
import tarfile

root = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "scripts"))
from public_history import check_path

parser = argparse.ArgumentParser()
parser.add_argument("--app", type=pathlib.Path)
parser.add_argument("--public", action="store_true")
parser.add_argument("--source", type=pathlib.Path)
args = parser.parse_args()
info = plistlib.loads((root / "Resources/Info.plist").read_bytes())
icon_digests = {
    "AppIcon.icns": "c0727a0c4e6443ec188efefbd4bcf223e180574efe16323586e04b49a05cc1c1",
    "Brand-64.png": "e1718cf7eac0277150a90dde399a0a464d100566247aaead46dac9ba6130a883",
}
screens = ["light", "dark", "compact", "advanced", "search-alignment"]
resources = ["RESOURCES.md", "DESIGN.md", "RELEASE.md", "USER_GUIDE.md", "EXAMPLES.md", "VALIDATION.md",
             "COMPATIBILITY.md", "ORIGINS.md", "LIQUID_GLASS_GUIDE.md",
             "search-ui-iterations.json", "ui-measurements.json", "benchmarks.json",
             *(f"images/{name}.png" for name in screens)]
offline_docs = {"USER_GUIDE.md", "EXAMPLES.md", "ORIGINS.md", "DESIGN.md"}


def verify_info(plist):
    for key in ["CFBundleDisplayName", "CFBundleExecutable", "CFBundleName"]:
        assert plist[key] == "Everything", key
    assert plist["CFBundleIdentifier"] == "local.everything.finder"
    assert plist["CFBundleIconFile"] == "AppIcon"
    assert plist["CFBundleShortVersionString"] == info["CFBundleShortVersionString"]
    assert plist["CFBundleVersion"] == info["CFBundleVersion"]
    assert plist["LSMinimumSystemVersion"] == info["LSMinimumSystemVersion"]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


verify_info(info)
for name, expected in icon_digests.items():
    assert digest(root / "Resources" / name) == expected, name
for asset in resources:
    assert (root / "docs" / asset).is_file(), asset
for name in screens:
    signature = (root / "docs/images" / (name + ".png")).read_bytes()[:8]
    assert signature == bytes.fromhex("89 50 4e 47 0d 0a 1a 0a"), name
if args.source:
    with tarfile.open(args.source, "r:gz") as source:
        prefix = "Everything-" + info["CFBundleShortVersionString"]
        paths = set()
        for entry in source:
            path = pathlib.PurePosixPath(entry.name)
            assert path.parts[0] == prefix and (entry.isfile() or entry.isdir()), entry.name
            if len(path.parts) > 1:
                relative = path.relative_to(prefix).as_posix()
                check_path(relative)
                if entry.isfile():
                    paths.add(relative)
    for name in ["LICENSE", "README.md", "README.en.md", "CONTRIBUTING.md", "AGENTS.md",
                 "Resources/THIRD_PARTY_NOTICES.txt", ".github/workflows/checks.yml",
                 "scripts/draw-icon.swift", "scripts/compact-icon.py", *("docs/" + f for f in resources)]:
        assert name in paths, name
elif args.public:
    tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
    for name in filter(None, tracked):
        check_path(name)
if args.app:
    app = args.app
    assert app.name == "Everything.app"
    contents = app / "Contents"
    actual = plistlib.loads((contents / "Info.plist").read_bytes())
    verify_info(actual)
    for name, expected in icon_digests.items():
        assert digest(contents / "Resources" / name) == expected, name
    assert digest(contents / "Resources/LICENSE") == digest(root / "LICENSE")
    assert digest(contents / "Resources/THIRD_PARTY_NOTICES.txt") == digest(root / "Resources/THIRD_PARTY_NOTICES.txt")
    for asset in offline_docs:
        page = contents / "Resources" / asset
        assert digest(page) == digest(root / "docs" / asset), asset
        for href in re.findall(r"\]\(([^)]+)\)", page.read_text(encoding="utf-8")):
            link = href.split("#", 1)[0]
            if link and not link.startswith(("https://", "http://", "mailto:")):
                assert (page.parent / link).is_file(), (asset, href)
    for asset in (set(resources) - offline_docs) | {"CONTRIBUTING.md"}:
        assert not (contents / "Resources" / asset).exists(), asset
    cli = subprocess.check_output([contents / "MacOS/wx", "--version"], text=True).strip()
    assert cli == "wx " + actual["CFBundleShortVersionString"], cli
    minimum = tuple(map(int, actual["LSMinimumSystemVersion"].split(".")))
    for binary in ("MacOS/Everything", "MacOS/wx", "Frameworks/libeverything_native.dylib"):
        build = subprocess.check_output(["xcrun", "vtool", "-show-build", contents / binary], text=True)
        version = tuple(map(int, re.search(r"\bminos\s+([\d.]+)", build).group(1).split(".")))
        assert version <= minimum, (binary, version, minimum)
        deps = subprocess.check_output(["otool", "-L", contents / binary], text=True)
        assert "@rpath/libeverything_native.dylib" in deps, binary
    if args.public:
        for entry in contents.rglob("*"):
            check_path(entry.relative_to(contents).as_posix())
print("PASS • Everything bundle identity, canonical icon and release inputs")
