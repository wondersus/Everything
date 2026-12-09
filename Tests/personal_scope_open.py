"""Exercise single-folder grants and progressive scope expansion in a synthetic home."""
import ctypes
import json
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import sys
import tempfile
import time

from privacy_scope import read_trap


class Buffer(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("length", ctypes.c_size_t)]


def check_disk_access_probe(library, work):
    # Inject each error before the OS reads the Trash. Other protected paths
    # terminate the subprocess on contact. The project can itself be in Documents.
    login = Path(pwd.getpwuid(os.geteuid()).pw_dir)
    if login.resolve() != login:
        return  # A redirected account is intentionally inconclusive.
    isolated_library = shutil.copy(library, work)
    protected = [login / name for name in ("Desktop", "Documents", "Downloads", "Music", "Pictures",
                                           "Movies", "Library/Mail", "Library/Messages",
                                           "Library/Mobile Documents", "Library/CloudStorage",
                                           "Library/Application Support/com.apple.TCC")]
    sandbox, flag, policy = read_trap(protected)
    trash = json.dumps(str(login / ".Trash"))
    probe = "import ctypes,sys; print(ctypes.CDLL(sys.argv[1]).cn_full_disk_access_status())"
    for error, expected in (("EPERM", 0), ("ENOENT", -1), ("EACCES", -1)):
        fault = f"(deny file-read* (with errno {error}) (literal {trash}))"
        status = subprocess.check_output(
            [sandbox, flag, policy + fault, "/usr/bin/python3", "-I", "-c", probe, isolated_library],
            cwd=work, env=dict(os.environ, HOME=str(login)), text=True)
        assert int(status) == expected, (error, status)


def loaded(library_path, index, mode):
    library = ctypes.CDLL(str(library_path))

    def signature(name, arguments, result=Buffer):
        function = getattr(library, name)
        function.argtypes, function.restype = arguments, result
        return function

    free = signature("cn_buffer_free", [Buffer], None)
    configure = signature("cn_configure_local_folders", [ctypes.c_bool])
    disk_access = signature("cn_full_disk_access_status", [], ctypes.c_int32)
    activate_folder = signature("cn_activate_personal_folder", [ctypes.c_uint8], ctypes.c_int32)
    open_index = signature("cn_engine_open_scoped", [ctypes.c_char_p, ctypes.c_bool, ctypes.POINTER(ctypes.c_void_p)])
    close = signature("cn_engine_close", [ctypes.c_void_p], None)
    watch = signature("cn_watch", [ctypes.c_void_p, ctypes.c_bool, ctypes.c_char_p])
    poll = signature("cn_poll", [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_bool])
    checkpoint = signature("cn_checkpoint", [ctypes.c_void_p, ctypes.c_bool])
    request = signature("cn_request_new", [], ctypes.c_void_p)
    free_request = signature("cn_request_free", [ctypes.c_void_p], None)
    search = signature("cn_search_ex", [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint64,
                                        ctypes.c_char_p, ctypes.c_char_p, ctypes.c_bool,
                                        ctypes.c_uint8, ctypes.c_char_p])
    rows = signature("cn_rows", [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_size_t, ctypes.c_size_t])

    def unpack(reply):
        try:
            return json.loads(ctypes.string_at(reply.data, reply.length))
        finally:
            free(reply)

    def open_profile():
        handle = ctypes.c_void_p()
        response = unpack(open_index(os.fsencode(index), True, ctypes.byref(handle)))
        assert response["status"] == "ok", response
        return handle, response

    generation = 0

    def paths(handle, query, flags=0):
        nonlocal generation
        generation += 1
        token = request()
        try:
            result = unpack(search(handle, token, generation, query.encode(), b"", False, flags, b""))
            assert result["status"] == "ok", (query, flags, result)
            if result["total"] == 0:
                return set()
            page = unpack(rows(handle, generation, 0, 20))
            assert page["status"] == "ok" and result["total"] == len(page["rows"]), (query, result, page)
            return {entry["path"] for entry in page["rows"]}
        finally:
            free_request(token)

    def poll_updates(handle):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            event = unpack(poll(handle, 0, False))
            assert event["status"] == "ok", event
            yield event
            time.sleep(0.005)
        raise AssertionError(f"Scope update timed out: {event}")

    home = Path.home()
    assert home.is_relative_to("/private/tmp"), "Fixture needs an isolated account directory"
    activate = mode == "--activate"
    access = unpack(configure(mode not in ("--activate", "--revoke")))["local_search"]["folders"]
    assert disk_access() == -1, "A synthetic account cannot establish Full Disk Access"
    if mode in ("--priority", "--resume", "--finished", "--revoke", "--redirect"):
        package = home / "Downloads/DADALIFE.bundle.2024.2.CE.dmg"
        expected = {str(package), str(package / package.name)}
        handle, response = open_profile()
        try:
            old_file = home / "before-upgrade.txt"
            assert paths(handle, "exact:before-upgrade.txt") == {str(old_file)}
            assert not paths(handle, "exact:private-note.txt")
            if mode == "--revoke":
                assert not paths(handle, "dadalife")
                assert not paths(handle, "desktop/coding/samplekit")
                return
            assert set(access.values()) == {"available"}, access
            if mode == "--finished":
                assert not response.get("scope_updating") and not response["privacy_expanded"], response
                assert paths(handle, "dadalife") == expected
                assert paths(handle, "desktop/coding/samplekit") == {str(home / "Desktop/Coding/samplekit")}
                assert paths(handle, "exact:unselected-note.txt") == {str(home / "Documents/unselected-note.txt")}
                return
            assert response.get("scope_updating") and not response["privacy_expanded"], response
            assert unpack(watch(handle, False, os.fsencode(index)))["status"] == "ok"
            if mode == "--redirect":
                # Access was valid at open. When its turn arrives Desktop now
                # points into Pictures, which the subprocess sandbox forbids reading.
                desktop = home / "Desktop"
                moved = home.parent / "temporarily-unavailable"
                desktop.rename(moved)
                try:
                    desktop.symlink_to(home / "Pictures", target_is_directory=True)
                    try:
                        for event in poll_updates(handle):
                            assert not event["needs_rescan"], event
                            if not event["scope_updating"]:
                                break
                        assert not paths(handle, "desktop/coding/samplekit")
                        assert not paths(handle, "exact:private-note.txt")
                        assert paths(handle, "dadalife") == expected
                        assert paths(handle, "exact:unselected-note.txt") == {str(home / "Documents/unselected-note.txt")}
                        assert unpack(checkpoint(handle, True))["status"] == "ok"
                    finally:
                        desktop.unlink()
                finally:
                    moved.rename(desktop)
                return
            if mode == "--priority":
                assert not paths(handle, "dadalife"), "The previous snapshot should be searchable immediately"
            for event in poll_updates(handle):
                assert not event["needs_rescan"], event
                if mode == "--priority" and event.get("scope_published"):
                    assert event["changed"] and event["scope_updating"], event
                    assert paths(handle, "dadalife") == expected
                    assert not paths(handle, "desktop/coding/samplekit")
                    assert not paths(handle, "exact:unselected-note.txt")
                    break
                if not event["scope_updating"]:
                    assert mode == "--resume", "Downloads must be searchable before the other directories finish"
                    assert paths(handle, "dadalife") == expected
                    assert paths(handle, "desktop/coding/samplekit") == {str(home / "Desktop/Coding/samplekit")}
                    assert paths(handle, "exact:unselected-note.txt") == {str(home / "Documents/unselected-note.txt")}
                    break
            assert paths(handle, "exact:before-upgrade.txt") == {str(old_file)}
            assert not paths(handle, "exact:private-note.txt")
            assert unpack(checkpoint(handle, True))["status"] == "ok"
        finally:
            close(handle)
        return
    assert access["Desktop"] == ("off" if activate else "available"), access
    desktop = home / "Desktop/Coding"
    if activate:
        documents = home / "Documents"
        documents.mkdir()
        (documents / "unselected-note.txt").touch()
        handle, _ = open_profile()
        assert not paths(handle, "desktop/coding/samplekit")
        close(handle)
        assert activate_folder(0) == 0
        assert disk_access() == -1, "Access to Desktop alone cannot establish Full Disk Access"
    handle, response = open_profile()
    try:
        for flags in (0, 2, 8, 10):
            assert paths(handle, "desktop/coding/samplekit", flags) == {str(desktop / "samplekit")}
            assert paths(handle, "desktop/**/samplekit/", flags) == {str(desktop / "samplekit")}
        assert paths(handle, f'"{desktop}/samplekit"') == {str(desktop / "samplekit")}
        assert paths(handle, "desktop/coding/cafe", 0) == set()
        assert paths(handle, "desktop/coding/cafe", 8) == {str(desktop / "Café")}
        assert paths(handle, "exact:before-upgrade.txt") == {str(home / "before-upgrade.txt")}
        assert not paths(handle, "exact:private-note.txt"), "Unselected folders must stay excluded"
        if activate:
            assert not paths(handle, "exact:unselected-note.txt"), "Only Desktop was activated"
            assert unpack(watch(handle, False, os.fsencode(index)))["status"] == "ok"
            assert unpack(checkpoint(handle, True))["status"] == "ok"
    finally:
        close(handle)
    if activate:
        handle, saved = open_profile()
        try:
            assert not saved["privacy_expanded"] and saved["total"] == response["total"], saved
            assert paths(handle, "desktop/coding/samplekit") == {str(desktop / "samplekit")}
        finally:
            close(handle)
    print(json.dumps(response))


if len(sys.argv) == 4 and sys.argv[1] in ("--open", "--activate", "--priority", "--resume", "--finished", "--revoke", "--redirect"):
    loaded(Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[1])
else:
    bundle = Path(sys.argv[1]).resolve()
    wx = bundle / "Contents/MacOS/wx"
    library = bundle / "Contents/Frameworks/libeverything_native.dylib"
    with tempfile.TemporaryDirectory(prefix="wx-selective-scope-", dir="/private/tmp") as tmp:
        work = Path(tmp).resolve()
        check_disk_access_probe(library, work)
        home, profile = work / "account", work / "profile"
        coding = home / "Desktop/Coding"
        (coding / "samplekit").mkdir(parents=True)
        (coding / "Café").mkdir()
        (home / "Pictures").mkdir()
        (home / "Pictures/private-note.txt").touch()
        profile.mkdir()
        (profile / "preferences.json").write_text('{"localSearchEnabled":false}')
        index = profile / "everything-mac.db"
        env = dict(os.environ, HOME=str(home), EVERYTHING_PROFILE=str(profile))
        # Save a sentinel outside Desktop. A complete rescan would remove it.
        sentinel = home / "before-upgrade.txt"
        sentinel.touch()
        scanned = json.loads(subprocess.check_output(
            [wx, "--index", index, "scan", home, "--exclude", "Downloads/skip/**"], env=env))
        sentinel.unlink()
        priority_index = profile / "priority.db"
        priority_index.write_bytes(index.read_bytes())
        for mode in ("--open", "--activate"):
            data = json.loads(subprocess.check_output([
                sys.executable, __file__, mode, library, index
            ], env=env))
            assert data["status"] == "ok" and data["privacy_expanded"] is False, data
            assert data["total"] == scanned["count"] + 4, (scanned, data)
        package = home / "Downloads/DADALIFE.bundle.2024.2.CE.dmg"
        package.mkdir(parents=True)
        (package / package.name).touch()
        skip = home / "Downloads/skip"
        skip.mkdir()
        (skip / "dadalife.txt").touch()
        private = [home / "Pictures", home / "Downloads/Hidden.photoslibrary"]
        private[1].mkdir()
        (private[1] / "private-note.txt").touch()
        # Separate processes also reset per-process grants. Revoke reads the
        # partially saved snapshot without checkpointing over the next test.
        def verify_stage(mode, snapshot):
            protected = private
            if mode == "--revoke":
                protected = private + [home / f for f in ("Desktop", "Documents", "Downloads")]
            subprocess.run([*read_trap(protected), sys.executable, __file__, mode, library, snapshot],
                           env=env, check=True, timeout=25)

        verify_stage("--priority", priority_index)
        redirected_index = profile / "redirected.db"
        redirected_index.write_bytes(priority_index.read_bytes())
        for mode in ("--revoke", "--resume", "--finished"):
            verify_stage(mode, priority_index)
        verify_stage("--redirect", redirected_index)
        verify_stage("--finished", redirected_index)
    print("PASS • initial and in-app desktop permission expansion, bare path searches and private folder boundaries")
    print("PASS • Downloads published first, early checkpoint, revocation, redirected folder and recovery")
