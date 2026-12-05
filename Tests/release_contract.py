"""Check the portable release contract and the contents of an optional built app."""
import argparse
import hashlib
import pathlib
import plistlib
import subprocess
import sys
import tarfile

root = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--app", type=pathlib.Path)
parser.add_argument("--public", action="store_true")
parser.add_argument("--source", type=pathlib.Path)
args = parser.parse_args()
info = plistlib.loads((root / "Resources/Info.plist").read_bytes())
original_icon = "d3c5f8081442c75faefc8ae267a817190ff05e7693111351ba8bcafa5c064328"


def verify_info(plist):
    for key in ["CFBundleDisplayName", "CFBundleExecutable", "CFBundleName"]:
        assert plist[key] == "Everything", key
    assert plist["CFBundleIdentifier"] == "local.everything.finder"
    assert plist["CFBundleIconFile"] == "AppIcon"
    assert plist["CFBundleShortVersionString"] == info["CFBundleShortVersionString"]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


verify_info(info)
assert digest(root / "Resources/AppIcon.icns") == original_icon
if args.source:
    with tarfile.open(args.source, "r:gz") as source:
        paths = [pathlib.PurePosixPath(entry.name) for entry in source]
    assert all(not {"design", ".git", "target", "build", ".toolchains", ".build"}.intersection(p.parts)
               and p.suffix.lower() not in {".ttf", ".db", ".dmg"} for p in paths)
    for name in ["LICENSE", "README.md", "CONTRIBUTING.md", "AGENTS.md", "docs/LIQUID_GLASS_GUIDE.md"]:
        assert any(str(p).endswith("/" + name) for p in paths), name
if args.app:
    app = args.app
    assert app.name == "Everything.app"
    contents = app / "Contents"
    actual = plistlib.loads((contents / "Info.plist").read_bytes())
    verify_info(actual)
    assert digest(contents / "Resources/AppIcon.icns") == original_icon
    assert (contents / "Resources/Brand-64.png").read_bytes() == (root / "Resources/Brand-64.png").read_bytes()
    assert (contents / "Resources/THIRD_PARTY_NOTICES.txt").is_file()
    assert (contents / "Resources/LIQUID_GLASS_GUIDE.md").is_file()
    for asset in ["search-ui-iterations.json", "benchmarks.json", "images/search-alignment.png"]:
        assert (contents / "Resources" / asset).is_file(), asset
    cli = subprocess.check_output([contents / "MacOS/wx", "--version"], text=True).strip()
    assert cli == "wx " + actual["CFBundleShortVersionString"], cli
    if args.public:
        assert not list(contents.rglob("*.ttf"))
print("PASS • Everything bundle identity, canonical icon and release inputs")
