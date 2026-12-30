"""Publish the public source history and verified, versioned release assets."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

from public_history import ROOT, git, prepare


def run(*args, cwd=ROOT):
    return subprocess.check_output(list(map(str, args)), cwd=cwd, text=True).strip()


def gh(*args):
    return run("gh", *args)


def api_exists(endpoint):
    response = subprocess.run(["gh", "api", "--include", "--silent", endpoint],
                              capture_output=True, text=True)
    if response.returncode == 0:
        return True
    if re.search(r"^HTTP/\S+ 404\b", response.stdout, re.M):
        return False
    raise SystemExit(response.stderr.strip() or "GitHub API unavailable")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_disk_image(dmg, source, work):
    run("hdiutil", "verify", "-quiet", dmg)
    with tempfile.TemporaryDirectory() as mount:
        run("hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", mount, "-quiet", dmg)
        try:
            app = Path(mount) / "Everything.app"
            run("codesign", "--verify", "--deep", "--strict", app)
            run("python3", "Tests/release_contract.py", "--source", source, "--app", app, "--public", cwd=work)
        finally:
            run("hdiutil", "detach", "-quiet", mount)


def release_info(repo, tag):
    return json.loads(gh("release", "view", tag, "--repo", repo, "--json", "isDraft,url,assets"))


def release_notes(work, repo, tag):
    notes = (work / "docs/RELEASE.md").read_text()
    headings = list(re.finditer(r"(?m)^## (\d+\.\d+\.\d+)\b", notes))
    if not headings or headings[0][1] != tag[1:]:
        raise SystemExit(f"Release notes must start with the changes for {tag}")
    if len(headings) > 1:
        notes = notes[:headings[1].start()].rstrip() + "\n"
    notes = re.sub(r"\]\(([A-Z_]+\.md(?:#[^)]*)?)\)", lambda m: f"](https://github.com/{repo}/blob/{tag}/docs/{m[1]})", notes)
    return notes


def published_tip(work, branch, settings):
    """Keep public-only commit history while publishing the exact verified tree."""
    release = git(work, "rev-parse", "HEAD")
    branch_ref = "refs/heads/" + branch
    if not git(work, *settings, "ls-remote", "--heads", "origin", branch_ref):
        return release
    git(work, *settings, "fetch", "--quiet", "--no-tags", "origin", branch_ref)
    tip = git(work, "rev-parse", "FETCH_HEAD")
    base = git(work, "merge-base", release, tip)
    if base == tip:
        return release
    if base == release:
        return tip
    # A mirror of the public tree in the reviewed development history proves the
    # new snapshot accounts for edits made between releases, even on overlapping lines.
    tree = git(work, "rev-parse", release + "^{tree}")
    if git(work, "rev-parse", tip + "^{tree}") not in git(ROOT, "log", "--format=%T", "HEAD").splitlines():
        merge = subprocess.run(["git", "merge-tree", "--write-tree", tip, release],
                               cwd=work, capture_output=True, text=True)
        if merge.returncode or merge.stdout.strip() != tree:
            raise SystemExit("Reconcile the public branch into the development history before publishing.")
    return git(work, "commit-tree", tree, "-p", tip, "-p", release,
               "-m", "Publish " + git(work, "describe", "--tags", "--exact-match", release))


def publish(repo, work, tag, files):
    owner = repo.split("/")[0]
    account = json.loads(gh("api", "user"))
    if owner.casefold() != account["login"].casefold() and json.loads(gh("api", "users/" + owner))["type"] != "Organization":
        raise SystemExit(f"Sign in as {owner} to publish to the requested personal repository.")
    if not api_exists("repos/" + repo):
        gh("repo", "create", repo, "--public", "--description",
           "Native macOS file search with Liquid Glass, SwiftUI, AppKit and Rust.")
    metadata = json.loads(gh("api", "repos/" + repo))
    if metadata["private"] or not metadata["permissions"]["push"]:
        raise SystemExit("The requested public repository is not writable by this account.")
    repo = metadata["full_name"]
    notes = release_notes(work, repo, tag)
    branch = metadata["default_branch"] or "main"
    url = "https://github.com/" + repo + ".git"
    if "origin" not in git(work, "remote").splitlines():
        git(work, "remote", "add", "origin", url)
    if git(work, "remote", "get-url", "origin") != url or git(work, "remote", "get-url", "--push", "origin") != url:
        raise SystemExit("The public checkout points at another repository.")
    settings = ["-c", "credential.https://github.com.helper=",
                "-c", "credential.https://github.com.helper=!gh auth git-credential"]
    refs = ["refs/tags/" + t for t in git(work, "tag", "--list").splitlines()]
    tip = published_tip(work, branch, settings)
    git(work, *settings, "push", "--atomic", "origin", tip + ":refs/heads/" + branch, *refs)
    remote = {ref: oid for oid, ref in (line.split() for line in git(work, *settings, "ls-remote",
              "origin", "refs/heads/" + branch, *refs).splitlines())}
    if remote.get("refs/heads/" + branch) != tip or any(
            remote.get(ref) != git(work, "rev-parse", ref) for ref in refs):
        raise SystemExit("Remote Git references differ from the verified release.")
    if metadata["permissions"].get("admin"):
        topics = sorted({"macos", "file-search", "liquid-glass", "swiftui", "rust"} - set(metadata.get("topics", [])))
        if topics:
            gh("repo", "edit", repo, "--add-topic", ",".join(topics))
    with tempfile.TemporaryDirectory() as directory:
        temp = Path(directory)
        notes_path = temp / "release-notes.md"
        notes_path.write_text(notes)
        releases = gh("api", "--paginate", "repos/" + repo + "/releases?per_page=100", "--jq", ".[].tag_name").splitlines()
        if tag not in releases:
            gh("release", "create", tag, "--repo", repo, "--draft", "--verify-tag",
               "--title", notes.splitlines()[0].removeprefix("# ").strip(), "--notes-file", notes_path)
        release = release_info(repo, tag)
        existing = {a["name"]: a.get("digest") for a in release["assets"]}
        expected = {f.name: "sha256:" + sha(f) for f in files}
        for f in files:
            if f.name not in existing:
                gh("release", "upload", tag, f, "--repo", repo)
            elif existing[f.name] != expected[f.name]:
                raise SystemExit("An existing asset differs: " + f.name)
        actual = {a["name"]: a.get("digest") for a in release_info(repo, tag)["assets"]}
        if any(actual.get(k) != v for k, v in expected.items()):
            raise SystemExit("GitHub release asset digests differ from the local files.")
        if release["isDraft"]:
            gh("release", "edit", tag, "--repo", repo, "--notes-file", notes_path, "--draft=false", "--latest")
        final = release_info(repo, tag)
        if final["isDraft"]:
            raise SystemExit("The release is still a draft.")
        download = temp / "download"
        download.mkdir()
        patterns = [arg for f in files for arg in ("--pattern", f.name)]
        gh("release", "download", tag, "--repo", repo, "--dir", download, *patterns)
        if any(sha(download / f.name) != sha(f) for f in files):
            raise SystemExit("Downloaded release files differ from the local files.")
        run("shasum", "-a", "256", "-c", "SHA256SUMS", cwd=download)
        check_disk_image(download / files[0].name, download / files[1].name, work)
        print(final["url"])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("repository", nargs="?", help="GitHub owner/repository")
    parser.add_argument("--prepare-only", action="store_true", help="Verify the release locally")
    args = parser.parse_args()
    if not args.prepare_only and not re.fullmatch(r"[\w.-]+/[\w.-]+", args.repository or "", re.ASCII):
        parser.error("Use a GitHub owner/repository.")
    version = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    tag = "v" + version
    work = prepare()
    out = ROOT / "build/release" / version
    dmg, source, sums = [out / n for n in (f"Everything-{version}-arm64.dmg", f"Everything-{version}-source.tar.gz", "SHA256SUMS")]
    if not sums.exists():
        raise SystemExit("Build this version first with ./scripts/public-release.sh")
    expected = {sha(f) + "  " + f.name for f in (dmg, source)}
    if set(sums.read_text().splitlines()) != expected:
        raise SystemExit("SHA256SUMS differs from the two release artifacts.")
    canonical = subprocess.check_output(["git", "archive", "--format=tar", "--prefix=Everything-" + version + "/", tag], cwd=work)
    if gzip.decompress(source.read_bytes()) != canonical:
        raise SystemExit("Source archive differs from its public Git tag.")
    check_disk_image(dmg, source, work)
    if args.prepare_only:
        print(work)
    else:
        publish(args.repository, work, tag, [dmg, source, sums])


if __name__ == "__main__":
    main()
