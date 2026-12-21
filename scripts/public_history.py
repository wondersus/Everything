"""Export the tagged, redistributable snapshots into an independent Git history."""
import io
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import subprocess
import tempfile
import tarfile


ROOT = Path(__file__).resolve().parents[1]
PRIVATE_PARTS = {".git", ".build", ".toolchains", "target", "build", "design", ".ds_store", ".trae"}
PRIVATE_SUFFIXES = {".ttf", ".ttc", ".otf", ".woff", ".woff2", ".db", ".sqlite",
                    ".sqlite3", ".dmg", ".zip", ".p12", ".pem", ".key", ".mobileprovision"}


def check_path(name):
    path = PurePosixPath(name)
    parts = tuple(p.lower() for p in path.parts)
    if (path.is_absolute() or not parts or ".." in parts or PRIVATE_PARTS.intersection(parts)
            or parts[:2] == ("resources", "fonts") or parts[:3] == ("site", "public", "downloads")
            or path.suffix.lower() in PRIVATE_SUFFIXES
            or any(p == ".env" or p.startswith(".env.") for p in parts)):
        raise ValueError(f"Private or invalid public path: {name}")


def git(work, *args, env=None):
    return subprocess.check_output(["git", *map(str, args)], cwd=work, env=env, text=True).strip()


def version_number(tag):
    match = re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)", tag)
    return tuple(map(int, match.groups())) if match else ()


def snapshot(tree, ref):
    data = subprocess.check_output(["git", "archive", "--format=tar", ref], cwd=ROOT)
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for entry in archive:
            check_path(entry.name)
            target = tree / entry.name
            if entry.isdir():
                target.mkdir(parents=True, exist_ok=True)
            elif entry.isfile():
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.extractfile(entry) as src, target.open("xb") as dst:
                    shutil.copyfileobj(src, dst)
                target.chmod(entry.mode & 0o777)
            else:
                raise ValueError(f"Unexpected archive member: {entry.name}")


def prepare():
    if git(ROOT, "status", "--porcelain", "--untracked-files=no"):
        raise SystemExit("Commit the tracked release sources before exporting.")
    version = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    tag = "v" + version
    if not version_number(tag):
        raise SystemExit(f"Unexpected bundle version: {version}")
    tags = git(ROOT, "tag", "--merged", "HEAD", "--list", "v*").splitlines()
    if git(ROOT, "tag", "--list", tag) and tag not in tags:
        raise SystemExit(f"{tag} already exists on a different history.")
    release_ref = tag if tag in tags else "HEAD"
    previous = sorted((t for t in tags if (0, 16, 0) <= version_number(t) < version_number(tag)),
                      key=version_number)
    releases = [(t, t) for t in previous] + [(tag, release_ref)]
    base = ROOT / "build/github"
    base.mkdir(parents=True, exist_ok=True)
    destination = base / (version + "-" + git(ROOT, "rev-parse", "--short=12", release_ref + "^{commit}"))
    with tempfile.TemporaryDirectory(dir=base) as scratch:
        checkout = Path(scratch) / "public"
        git(base, "init", "--quiet", "-b", "main", checkout)
        git(checkout, "config", "user.name", "Everything contributors")
        git(checkout, "config", "user.email", "maintainers@everything.invalid")
        parent = None
        for label, ref in releases:
            with tempfile.TemporaryDirectory(dir=scratch) as directory:
                tree = Path(directory)
                snapshot(tree, ref)
                info = plistlib.loads((tree / "Resources/Info.plist").read_bytes())
                if "v" + info["CFBundleShortVersionString"] != label:
                    raise SystemExit(f"Bundle version differs from {label}")
                git(tree, "--git-dir", checkout / ".git", "--work-tree", tree,
                    "-c", "core.autocrlf=false", "add", "--force", "--all", "--", ".")
                tree_id = git(checkout, "write-tree")
            date = git(ROOT, "show", "-s", "--format=%cI", ref + "^{commit}")
            env = {**os.environ, "GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date,
                   "GIT_AUTHOR_NAME": "Everything contributors", "GIT_COMMITTER_NAME": "Everything contributors",
                   "GIT_AUTHOR_EMAIL": "maintainers@everything.invalid", "GIT_COMMITTER_EMAIL": "maintainers@everything.invalid"}
            parents = ["-p", parent] if parent else []
            parent = git(checkout, "commit-tree", tree_id, *parents, "-m", "Release Everything " + label[1:], env=env)
            git(checkout, "update-ref", "refs/tags/" + label, parent)
        git(checkout, "update-ref", "refs/heads/main", parent)
        git(checkout, "reset", "--hard", "--quiet", "HEAD")
        if destination.exists():
            refs = ("show-ref", "--heads", "--tags")
            if git(destination, "status", "--porcelain") or git(destination, *refs) != git(checkout, *refs):
                raise SystemExit(f"Existing public checkout differs: {destination}")
        else:
            checkout.rename(destination)
    return destination


if __name__ == "__main__":
    print(prepare())
