"""Exercise a full local-scope lifecycle in new synthetic accounts.

Reads of protected sentinels kill the scanner. The caller never changes TCC or
runs a test against the real account's index. See docs/VALIDATION.md.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import tempfile
import time


def read_trap(folders, bundles=()):
    rules = " ".join(f"(subpath {json.dumps(str(path))})" for path in folders)
    packages = "".join(
        f"(deny file-read-data (with send-signal SIGKILL) (literal {json.dumps(str(app))}))"
        for app in bundles)
    return [
        "/usr/bin/sandbox-exec", "-p",
        f"(version 1) (allow default) (deny file-read* (with send-signal SIGKILL) {rules}){packages}",
    ]


def results(stdout):
    return {row["filename"] for row in json.loads(stdout)}


def write(path, body="local fixture"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(body, encoding="utf-8")
    return str(path)


def run_round(wx, previous_wx, number):
    with tempfile.TemporaryDirectory(prefix="wx-scope-", dir="/private/tmp") as temp:
        base = Path(temp).resolve()
        home, profile = base / "account", base / "profile"
        profile.mkdir()
        env = {**os.environ, "HOME": str(home), "EVERYTHING_PROFILE": str(profile)}
        prefs = profile / "preferences.json"
        index = profile / "everything-mac.db"
        label = f"scope-marker-{number:02}"
        marker = label + " 资料.txt"
        project = home / "Projects"
        public = write(project / marker)
        doc = write(home / "Documents" / "两级 目录" / marker)
        desktop = home / "Desktop"
        downloads = home / "Downloads"
        media_folders = [home / name for name in ("Movies", "Music", "Pictures")]
        app = home / "Applications/Photo Tools/Demo.APP"
        private = [
            home / name for name in (
                "Music/Music", "Music/iTunes", "Movies/TV", "Movies/iMovie Events",
                "Movies/iMovie Projects", "Pictures/Family.photoslibrary", "Pictures/Photo Booth Library",
                "Pictures/iPhoto Library", "Pictures/Aperture Library", "iCloud Drive",
                ".Trash", "Library/Mobile Documents",
                "Library/CloudStorage", "Library/Mail", "Library/Containers",
                "Library/Messages",
            )
        ] + [project / "Moved.PHOTOSLIBRARY", project / "Old.musiclibrary",
             project / ".Spotlight-V100", app / "Contents"]
        for folder in private:
            write(folder / marker, "protected sentinel")
        (project / "shortcut").symlink_to(home / "Music/Music", target_is_directory=True)
        local = {doc, write(home / "Movies/TV clips" / (label + ".mov")),
                 write(home / "Music/Studio/Music" / (label + ".wav")),
                 write(home / "Pictures/Exports" / (label + ".jpg"))}
        scenario = ("real-folders", "cloud-desktop", "missing-downloads",
                    "provider-desktop", "local-desktop-redirect")[number % 5]
        if scenario == "cloud-desktop":
            desktop.symlink_to(home / "Library/Mobile Documents", target_is_directory=True)
        elif scenario == "local-desktop-redirect":
            target = base / "redirect-target"
            write(target / marker)
            desktop.symlink_to(target, target_is_directory=True)
            private.append(target)
        else:
            entry = write(desktop / marker)
            if scenario == "provider-desktop":
                subprocess.run(["/usr/bin/xattr", "-w", "com.apple.icloud.everything-test", "1", desktop],
                               check=True, capture_output=True)
            else:
                local.add(entry)
        if scenario != "missing-downloads":
            local.add(write(downloads / marker))
        media = write(project / "Images" / (label + ".jpg"))
        hidden = write(project / ".hidden" / (label + ".txt"))
        stub = Path(write(project / (label + ".icloud")))
        private.extend([stub, project / "Late.photoslibrary"])
        basic = {public, media, hidden}

        quiet = read_trap(private + [desktop, home / "Documents", downloads, *media_folders], [app])
        expanded = read_trap(private, [app])
        canary = subprocess.run([*expanded, "/bin/cat", private[0] / marker], capture_output=True)
        assert canary.returncode == -signal.SIGKILL, "the protected-read canary must fire"
        app_test = subprocess.run([*expanded, "/bin/ls", app], capture_output=True)
        assert app_test.returncode == -signal.SIGKILL, "bundle enumeration must be trapped"

        def run(*args, guard=expanded, binary=wx, check=True):
            result = subprocess.run([*guard, binary, *args], env=env, capture_output=True,
                                    text=True, timeout=20)
            if check and result.returncode:
                raise RuntimeError((result.args[-4:], result.returncode, result.stderr[-300:]))
            return result

        def query(query=label, guard=expanded):
            return results(run("search", query, "-f", "json", guard=guard).stdout)

        # The basic index remains searchable, including ordinary media and hidden files.
        prefs.write_text('{"localSearchEnabled":false}')
        run("scan", str(home), guard=quiet)
        assert query(guard=quiet) == basic
        assert query("ext:app", guard=quiet) == {str(app)}
        assert run("scan", str(app), guard=quiet, check=False).returncode > 0
        denied = run("scan", str(project / "shortcut" / "child"), guard=quiet, check=False)
        assert denied.returncode > 0 and "隐私" in denied.stderr
        assert query(guard=quiet) == basic

        if previous_wx is not None:
            # A genuine old snapshot can contain paths excluded by today's policy.
            # Produce it without the trap, using only the synthetic account.
            prefs.write_text('{"includeLocalUserFolders":false,"localSearchEnabled":false}')
            run("scan", str(home), guard=[], binary=previous_wx)
            assert query(guard=quiet) == basic
            assert query("ext:app", guard=quiet) == {str(app)}

        # The new default also applies to profiles where the old disabled key was saved.
        prefs.write_text('{"includeLocalUserFolders":false}' if number % 2 else "{}")
        startup = time.monotonic()
        timings = {}

        def live(watcher, expression, expected):
            begin = time.monotonic()
            latest = None
            while time.monotonic() - begin < 20:
                if watcher.poll() is not None:
                    raise RuntimeError(f"watch stopped early ({watcher.returncode})")
                reply = run("live", expression, "--limit", "64", check=False)
                if reply.returncode == 0:
                    payload = json.loads(reply.stdout)
                    latest = {item["filename"] for item in payload["results"]}
                    if latest == expected and payload["total"] == len(expected):
                        return time.monotonic() - begin
                time.sleep(0.10)
            raise AssertionError((expression, expected, latest))

        def start():
            watch = subprocess.Popen([*expanded, wx, "watch"], env=env, text=True,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                with selectors.DefaultSelector() as selector:
                    selector.register(watch.stdout, selectors.EVENT_READ)
                    if not selector.select(25):
                        raise TimeoutError("watch did not start")
                    response = watch.stdout.readline()
                if not response:
                    raise RuntimeError(watch.communicate(timeout=5)[1][-500:])
                payload = json.loads(response)
                assert payload["status"] == "watching" and payload["local_api"]
                return watch
            except BaseException:
                stop(watch)
                raise

        def stop(watch):
            if watch.poll() is None:
                watch.terminate()
            try:
                _, stderr = watch.communicate(timeout=20)
            except subprocess.TimeoutExpired:
                watch.kill()
                watch.communicate(timeout=5)
                raise
            assert watch.returncode == 0, (watch.returncode, stderr[-600:])

        watcher = start()
        try:
            live(watcher, label, basic | local)
            timings["upgrade_seconds"] = round(time.monotonic() - startup, 3)
            live(watcher, "ext:app", {str(app)})
            for folder in media_folders:
                live(watcher, f'{label} infolder:"~/{folder.name}"',
                     {name for name in local if Path(name).is_relative_to(folder)})
            live(watcher, f'{label} infolder:"~/Documents"', {doc})
            live(watcher, f'{label} parent:"{home / "Documents/两级 目录"}"', {doc})
            alias = Path("/tmp") / home.relative_to("/private/tmp")
            live(watcher, f'{label} infolder:"{alias / "Documents"}"', {doc})
            data_alias = Path("/System/Volumes/Data") / home.relative_to("/")
            live(watcher, f'{label} infolder:"{data_alias / "Documents"}"', {doc})
            dupe = run("scan", str(home), check=False)
            assert dupe.returncode > 0 and "另一进程" in dupe.stderr

            created = home / "Documents" / f"Live directory {number:02}"
            first = created / "一级" / (label + " 创建.txt")
            fresh = write(first)
            timings["create_seconds"] = round(live(watcher, label, basic | local | {fresh}), 3)
            second = first.with_name(label + " 改名.txt")
            first.rename(second)
            timings["rename_seconds"] = round(live(watcher, label, basic | local | {str(second)}), 3)
            outside = project / (label + " 移动.txt")
            second.rename(outside)
            timings["move_seconds"] = round(live(watcher, label, basic | local | {str(outside)}), 3)
            write(project / "Late.photoslibrary" / marker, "private event")
            write(home / "Music/Music/Media" / (label + " private.mp3"), "private event")
            write(app / "Contents/Resources" / (label + " private.png"), "private event")
            exported = home / "Pictures" / (label + " exported.jpg")
            local.add(write(exported))
            outside.unlink()
            timings["delete_seconds"] = round(live(watcher, label, basic | local), 3)
        finally:
            stop(watcher)
        assert query() == basic | local
        assert query("ext:app") == {str(app)}

        # Changes while the process is stopped are reconciled on reopening.
        new_doc = Path(doc).with_name(label + " 离线.txt")
        Path(doc).rename(new_doc)
        local.remove(doc)
        local.add(str(new_doc))
        watcher = start()
        try:
            timings["restart_seconds"] = round(live(watcher, label, basic | local), 3)
        finally:
            stop(watcher)

        # The first search after switching to basic drops old private-path rows.
        prefs.write_text('{"localSearchEnabled":false}')
        assert query(guard=quiet) == basic
        assert query(f'{label} infolder:"~/Documents"', guard=quiet) == set()
        before = hashlib.sha256(index.read_bytes()).digest()
        unavailable = run("scan", str(home / "Documents"), guard=quiet, check=False)
        assert unavailable.returncode > 0 and "隐私" in unavailable.stderr
        assert hashlib.sha256(index.read_bytes()).digest() == before
        return {"round": number, "scenario": scenario, "indexed_local": len(local), **timings}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wx", type=Path)
    parser.add_argument("--previous-wx", type=Path, action="append", default=[],
                        help="optional older wx, repeat to alternate genuine snapshot formats")
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--report", type=Path, help="write JSON samples with no machine paths")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    samples = []
    previous = [path.resolve() for path in args.previous_wx]
    for number in range(1, args.rounds + 1):
        old = previous[(number - 1) % len(previous)] if previous else None
        sample = run_round(args.wx.resolve(), old, number)
        samples.append(sample)
        print(f"PASS round {number:02}/{args.rounds:02} • {sample['scenario']}; "
              f"upgrade {sample['upgrade_seconds']:.2f}s; "
              f"create/rename/move/delete {sample['create_seconds']:.2f}/"
              f"{sample['rename_seconds']:.2f}/{sample['move_seconds']:.2f}/{sample['delete_seconds']:.2f}s; "
              f"restart {sample['restart_seconds']:.2f}s", flush=True)
    if args.report:
        args.report.write_text(json.dumps(samples, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
