"""A live upgrade adds only the newly allowed standard folder from disk."""
import ctypes
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


class Buffer(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("length", ctypes.c_size_t)]


def loaded(library_path, index, activate):
    library = ctypes.CDLL(str(library_path))

    def signature(name, arguments, result=Buffer):
        function = getattr(library, name)
        function.argtypes, function.restype = arguments, result
        return function

    free = signature("cn_buffer_free", [Buffer], None)
    configure = signature("cn_configure_local_folders", [ctypes.c_bool])
    activate_folder = signature("cn_activate_personal_folder", [ctypes.c_uint8], ctypes.c_int32)
    open_index = signature("cn_engine_open_scoped", [ctypes.c_char_p, ctypes.c_bool, ctypes.POINTER(ctypes.c_void_p)])
    close = signature("cn_engine_close", [ctypes.c_void_p], None)
    watch = signature("cn_watch", [ctypes.c_void_p, ctypes.c_bool, ctypes.c_char_p])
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
            return {entry["path"] for entry in unpack(rows(handle, generation, 0, 20))["rows"]}
        finally:
            free_request(token)

    home = Path.home()
    assert home.is_relative_to("/private/tmp"), "Fixture needs an isolated account directory"
    access = unpack(configure(not activate))["local_search"]["folders"]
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


if len(sys.argv) == 4 and sys.argv[1] in ("--open", "--activate"):
    loaded(Path(sys.argv[2]), Path(sys.argv[3]), activate=sys.argv[1] == "--activate")
else:
    bundle = Path(sys.argv[1]).resolve()
    wx = bundle / "Contents/MacOS/wx"
    library = bundle / "Contents/Frameworks/libeverything_native.dylib"
    with tempfile.TemporaryDirectory(prefix="wx-selective-scope-", dir="/private/tmp") as tmp:
        work = Path(tmp).resolve()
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
        scanned = json.loads(subprocess.check_output([wx, "--index", index, "scan", home], env=env))
        sentinel.unlink()
        for mode in ("--open", "--activate"):
            data = json.loads(subprocess.check_output([
                sys.executable, __file__, mode, library, index
            ], env=env))
            assert data["status"] == "ok" and data["privacy_expanded"] is False, data
            assert data["total"] == scanned["count"] + 4, (scanned, data)
    print("PASS • initial and in-app desktop permission expansion, bare path searches and private folder boundaries")
