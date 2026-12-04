"""Publish a verified distribution to an empty repository or resume this exact release."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tarfile

parser = argparse.ArgumentParser()
parser.add_argument("repository", nargs="?", help="Confirmed GitHub owner/repository")
parser.add_argument("--prepare-only", action="store_true", help="Build the clean, tagged public checkout offline")
args = parser.parse_args()
if not args.prepare_only and not re.fullmatch(r"[\w.-]+/[\w.-]+", args.repository or "", re.ASCII):
    parser.error("Use a GitHub owner/repository.")
repo = args.repository
root = Path(__file__).resolve().parents[1]
out = root / "build/release"
version = plistlib.loads((root / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
tag = "v" + version
source = out / f"Everything-{version}-source.tar.gz"
files = [out / f"Everything-{version}-arm64.dmg", source, out / "SHA256SUMS"]


def run(*args, cwd=root):
    return subprocess.check_output(list(map(str, args)), cwd=cwd, text=True).strip()


def gh(*args):
    return run("gh", *args)


def git(work, *args):
    return run("git", *args, cwd=work)


def exists(endpoint):
    response = subprocess.run(["gh", "api", "--include", "--silent", endpoint],
                              capture_output=True, text=True)
    if response.returncode == 0:
        return True
    if re.search(r"^HTTP/\S+ 404\b", response.stdout, re.M):
        return False
    raise SystemExit(response.stderr.strip() or "GitHub API unavailable")


run("shasum", "-a", "256", "-c", "SHA256SUMS", cwd=out)
run("python3", "Tests/release_contract.py", "--source", source, "--app", out / "Everything.app", "--public")
archive_digest = hashlib.sha256(source.read_bytes()).hexdigest()
work = root / "build/github" / (version + "-" + archive_digest[:12])
if not (work / ".git").is_dir():
    work.mkdir(parents=True, exist_ok=True)
    if any(work.iterdir()):
        raise SystemExit("Public export directory is already in use.")
    with tarfile.open(source) as archive:
        for entry in archive:
            parts = Path(entry.name).parts
            if len(parts) < 2:
                continue
            if parts[0] != "Everything-" + version or ".." in parts or entry.issym() or entry.islnk():
                raise SystemExit("Unexpected archive member")
            if ".git" in parts or not (entry.isdir() or entry.isfile()):
                raise SystemExit("Unexpected archive file type")
            target = work.joinpath(*parts[1:])
            if entry.isdir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.extractfile(entry) as src, target.open("xb") as dst:
                    shutil.copyfileobj(src, dst)
                target.chmod(entry.mode & 0o777)
    git(work, "init", "-b", "main")
    git(work, "config", "user.name", "Everything contributors")
    git(work, "config", "user.email", "maintainers@everything.invalid")
    git(work, "add", ".")
    git(work, "commit", "-m", "Release Everything " + version)
    git(work, "tag", tag)
if git(work, "status", "--porcelain") or git(work, "rev-parse", tag) != git(work, "rev-parse", "HEAD"):
    raise SystemExit("The prepared public checkout has unexpected changes.")
if args.prepare_only:
    print(work)
    raise SystemExit(0)
account = json.loads(gh("api", "user"))
owner, name = repo.split("/")
if not exists("repos/" + repo):
    if owner.lower() != account["login"].lower():
        if json.loads(gh("api", "users/" + owner))["type"] != "Organization":
            raise SystemExit("Sign in to the target personal GitHub account.")
    gh("repo", "create", repo, "--public", "--description", "Native macOS file search with Liquid Glass, SwiftUI, AppKit and Rust.")
metadata = json.loads(gh("api", "repos/" + repo))
if metadata["private"] or not metadata["permissions"]["push"]:
    raise SystemExit("The requested public repository is not writable by this account.")
repo = metadata["full_name"]
destination = "https://github.com/" + repo + ".git"
if "origin" not in git(work, "remote").splitlines():
    git(work, "remote", "add", "origin", destination)
if git(work, "remote", "get-url", "origin") != destination or git(work, "status", "--porcelain"):
    raise SystemExit("Public checkout has unexpected changes.")
head = git(work, "rev-parse", "HEAD")
refs = git(work, "ls-remote", "origin", "refs/heads/*", "refs/tags/*")
if refs and any(line.split()[0] != head for line in refs.splitlines()):
    raise SystemExit("Remote already has independent history. No refs were changed.")
git(work, "push", "--atomic", "origin", "HEAD:refs/heads/main", "refs/tags/" + tag)
notes = (work / "docs/RELEASE.md").read_text()
notes = re.sub(r"\]\(([A-Z_]+\.md)\)", lambda m: f"](https://github.com/{repo}/blob/{tag}/docs/{m[1]})", notes)
notes_path = out / "release-notes.md"
notes_path.write_text(notes)
if not exists("repos/" + repo + "/releases/tags/" + tag):
    gh("release", "create", tag, "--repo", repo, "--draft", "--verify-tag", "--title", "Everything " + version,
       "--notes-file", notes_path)
release = json.loads(gh("release", "view", tag, "--repo", repo, "--json", "assets,isDraft,url"))
for f in files:
    local = "sha256:" + hashlib.sha256(f.read_bytes()).hexdigest()
    asset = next((a for a in release["assets"] if a["name"] == f.name), None)
    if asset is None:
        gh("release", "upload", tag, f, "--repo", repo)
    elif asset.get("digest") != local:
        raise SystemExit("An existing release asset differs: " + f.name)
assets = json.loads(gh("release", "view", tag, "--repo", repo, "--json", "assets"))["assets"]
by_name = {a["name"]: a.get("digest") for a in assets}
for f in files:
    assert by_name.get(f.name) == "sha256:" + hashlib.sha256(f.read_bytes()).hexdigest(), f.name
if release["isDraft"]:
    gh("release", "edit", tag, "--draft=false", "--latest", "--repo", repo)
print(gh("release", "view", tag, "--repo", repo, "--json", "isDraft,url"))
