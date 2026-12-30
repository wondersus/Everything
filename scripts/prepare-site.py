"""Stage only the public product site and two matching files from a verified release."""
import argparse
from pathlib import Path
import hashlib
import plistlib
import re
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "site/public"
ASSETS = ("app-icon.png", "demo-poster.webp", "search-and-inspect.mp4", "site.css", "site.js",
          *(f"workspace-{lang}{theme}{scale}.webp" for lang in ("", "zh-")
            for theme in ("dark", "light") for scale in ("", "-xl")))
PAGES = ("index.html", "en.html")


def check_site():
    version = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Invalid version")
    name = f"Everything-{version}-arm64.dmg"
    paths = [*PAGES, *("assets/" + f for f in ASSETS)]
    for rel in paths:
        src = SOURCE / rel
        if not src.is_file() or src.is_symlink() or src.resolve() != src:
            raise ValueError(f"Not a regular site source: {rel}")
    for page in PAGES:
        html = (SOURCE / page).read_text(encoding="utf-8")
        if html.count('href="downloads/' + name + '"') != 3 or 'href="downloads/SHA256SUMS"' not in html:
            raise ValueError(f"Check {page} download links for {version}")
        if f"https://github.com/wondersus/Everything/releases/tag/v{version}" not in html:
            raise ValueError(f"Release link missing in {page}")
        for dest in re.findall(r'(?:href|src|poster)="([^"?#]+)', html):
            if dest == "./" or dest.startswith(("https://", "mailto:")):
                continue
            if dest not in paths + ["downloads/" + name, "downloads/SHA256SUMS"]:
                raise ValueError(f"Unexpected {page} link: {dest}")
    return version, name, paths


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check source assets only")
    parser.add_argument("--release", type=Path, help="directory of already verified release assets")
    parser.add_argument("--out", type=Path, help="new directory, defaults to build/site-<version>")
    args = parser.parse_args()
    version, name, paths = check_site()
    if args.check:
        print(f"Site sources OK: {version}, {len(paths)} files")
        return
    release = args.release or ROOT / "build/release" / version
    out = (args.out or ROOT / "build" / ("site-" + version)).absolute()
    if out.exists() or out.is_symlink():
        sys.exit(f"Refusing to replace {out}. Specify a new --out directory.")
    sums = release / "SHA256SUMS"
    lines = sums.read_text(encoding="ascii").splitlines()
    wanted = {name, f"Everything-{version}-source.tar.gz"}
    if len(lines) != 2 or any(not re.fullmatch(r"[0-9a-f]{64}  \S+", s) for s in lines):
        sys.exit("Expected the two original SHA256SUMS lines")
    expected = {s[66:]: s[:64] for s in lines}
    if expected.keys() != wanted:
        sys.exit("Checksum filenames do not match release")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as stage:
        tree = Path(stage) / "public"
        (tree / "downloads").mkdir(parents=True)
        (tree / "assets").mkdir()
        for rel in paths:
            shutil.copyfile(SOURCE / rel, tree / rel)
        for rel in (name, "SHA256SUMS"):
            src = release / rel
            if src.is_symlink() or not src.is_file():
                sys.exit(f"Not a regular release asset: {rel}")
            shutil.copyfile(src, tree / "downloads" / rel)
        if hashlib.sha256((tree / "downloads" / name).read_bytes()).hexdigest() != expected[name]:
            sys.exit("DMG checksum mismatch")
        if (tree / "downloads/SHA256SUMS").read_text(encoding="ascii").splitlines() != lines:
            sys.exit("Checksums changed during packaging")
        tree.rename(out)
    print(out)


if __name__ == "__main__":
    main()
