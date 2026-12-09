"""End-to-end CLI, Windows EFU, HTTP, and ETP checks using disposable data."""
import base64
import csv
import io
import ftplib
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from contextlib import contextmanager

wx = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else pathlib.Path("target/release/wx").resolve()

def run(*args):
    return subprocess.check_output([wx, *map(str, args)], text=True)

@contextmanager
def serve(index, protocol, *extra, password=None):
    proc = subprocess.Popen([wx, "--index", index, "serve", "--protocol", protocol, *extra],
                            stdout=subprocess.PIPE, text=True,
                            env={**os.environ, 'EVERYTHING_PASSWORD':password or ''})
    try:
        address = urllib.parse.urlsplit(proc.stdout.readline().strip())
        assert address.port
        yield address
    finally:
        proc.terminate()
        proc.wait(timeout=6)

with tempfile.TemporaryDirectory() as temp:
    root = pathlib.Path(temp)
    source = root / "源文件"
    source.mkdir()
    (source / '报价, "修订".txt').write_text("跨平台内容")
    (source / "image.png").write_bytes(b"picture")
    index = root / "test.db"
    assert json.loads(run("--index", index, "scan", source))["count"] == 3
    assert run("--index", index, "search", "content:跨平台", "--count").strip() == "1"
    efu = root / "离线.efu"
    efu.write_bytes(subprocess.check_output([wx,"--index",index,"search","file:","--format","efu"]))
    with efu.open(newline="") as f:
        rows = list(csv.DictReader(f))
    assert len(rows) == 2 and all(r["Date Modified"] for r in rows)
    source.rename(root / "断开")
    assert json.loads(run("--index",efu,"search","ext:txt","-f","json"))[0]["size"] == 15
    with efu.open("a",newline="") as f:
        csv.writer(f).writerow([r"D:\资料\离线报告.pdf", 123, "133000000000000000", "",32])
    assert run("--index",efu,"search","size:123 ext:pdf").strip() == r"D:\资料\离线报告.pdf"
    assert run("--index",efu,"search","","--count").strip() == "3"
    shared = root / "shared.efu"
    with shared.open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["Filename", "Size", "Attributes"])
        writer.writerow([r"C:\A\B\first.txt", 1, 32])
        writer.writerow([r"C:\A\B\second.txt", 2, 32])
        writer.writerow([r"C:\A\B\sub\..\first.txt", 3, 32])
    exported = json.loads(run("--index", shared, "search", "ext:txt", "-f", "json"))
    assert len(exported) == 2
    assert {r["filename"]: r["size"] for r in exported} == {
        r"C:\A\B\sub\..\first.txt": 3, r"C:\A\B\second.txt": 2
    }
    for index_path in (index, efu, shared):
        for query in ("", "file:", "exact:no-such-entry"):
            command = [wx, "--index", index_path, "search", query]
            names = [row["filename"].encode() for row in
                     json.loads(subprocess.check_output([*command, "-f", "json"]))]
            for fmt, header, separator in (("txt", b"", b"\n"), ("nul", b"", b"\0"),
                                           ("m3u", b"#EXTM3U\n", b"\n")):
                expected = header + b"".join(name + separator for name in names)
                assert subprocess.check_output([*command, "-f", fmt]) == expected, (index_path, query, fmt)
    with serve(efu,"http") as endpoint:
        url = endpoint.geturl()+"/?"+urllib.parse.urlencode({"search":"ext:pdf","json":1,"path_column":1,"size_column":1})
        with urllib.request.urlopen(endpoint.geturl()+"/",timeout=5) as page:
            html = page.read().decode()
            assert "Everything" in html and "/assets/icon.png" in html
            bundled_font = (wx.parent.parent/"Resources/Fonts/Smartisan_Compact-Regular.ttf").is_file()
            assert ("/assets/regular.otf" in html) == bundled_font
        if wx.parent.name == "MacOS":
            assets = [("icon.png","image/png",b"\x89PNG")]
            if bundled_font: assets.append(("regular.otf","font/otf",b"OTTO"))
            for asset,mime,magic in assets:
                with urllib.request.urlopen(endpoint.geturl()+"/assets/"+asset,timeout=5) as data:
                    assert data.headers.get_content_type()==mime and data.read(4)==magic
        reply = json.load(urllib.request.urlopen(url,timeout=5))
        assert reply["totalResults"] == 1 and reply["results"][0]["name"] == "离线报告.pdf"
        assert reply["results"][0]["size"] == "123"
    with serve(efu,"etp") as endpoint, ftplib.FTP() as client:
        client.connect(endpoint.hostname,endpoint.port,timeout=5)
        client.login()
        client.sendcmd("SITE EVERYTHING SEARCH ext:pdf")
        client.sendcmd("SITE EVERYTHING PATH_COLUMN 1")
        result = client.sendcmd("SITE EVERYTHING QUERY")
        assert "RESULT_COUNT 1" in result and "FILE 离线报告.pdf" in result and r"PATH D:\资料" in result
        remote = json.loads(run("remote",endpoint.netloc,"ext:pdf","--json","--limit","1"))
        assert len(remote) == 1 and remote[0]["filename"] == r"D:\资料\离线报告.pdf"
    assert run("--index",efu,"search",r"^离线.*\.pdf$","--regex","--count").strip()=="1"
    work = root/"断开"
    payload = work/"image.png"
    restricted = root/"outside.txt"
    restricted.write_text("private fixture")
    (work/"outside-link").symlink_to(restricted)
    with serve(efu,"http","--share-folder",work,password="fixture-key") as endpoint:
        def request_download(filename, authenticated=True):
            request=urllib.request.Request(endpoint.geturl()+"/?"+urllib.parse.urlencode({"download":filename}))
            if authenticated:
                request.add_header("Authorization","Basic "+base64.b64encode(b"everything:fixture-key").decode())
            return urllib.request.urlopen(request,timeout=5)
        assert request_download(payload).read()==b"picture"
        for filename,auth,status in [(payload,False,401),(restricted,True,404),(work/"outside-link",True,404)]:
            try: request_download(filename,auth)
            except urllib.error.HTTPError as error: assert error.code == status
            else: raise AssertionError(filename)
    with serve(efu,"etp","--share-folder",work,password="fixture-key") as endpoint, ftplib.FTP() as client:
        client.connect(endpoint.hostname,endpoint.port,timeout=5)
        client.login("everything","fixture-key")
        assert "image.png" in client.nlst()
        output=io.BytesIO()
        client.retrbinary("RETR image.png",output.write)
        assert output.getvalue()==b"picture"
        assert client.size("image.png")==7
        assert "image.png" in dict(client.mlsd())
        sub=work/"sub";sub.mkdir()
        client.cwd("sub");assert client.pwd()=="/sub"
        client.cwd("..");assert client.pwd()=="/"
        try: client.retrbinary("RETR outside-link",io.BytesIO().write)
        except ftplib.error_perm: pass
        else: raise AssertionError("outside share")
    print("PASS • scan, regex/content, EFU and Windows paths, offline metadata, HTTP/ETP search, remote client, read-only transfers, authentication and share confinement")
