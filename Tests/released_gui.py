"""Check the packaged, signed GUI with synthetic content and no production profile."""
import json
from pathlib import Path
import platform
import subprocess
import sys
import tempfile


def check(app, work):
    def launch(name, *args):
        subprocess.run(["open", "-n", "-W", app, "--args", "--profile", work / (name + "-profile"),
                        *args], check=True, timeout=150)

    def report(path):
        result = json.loads(path.read_text())
        assert result["error"] is None, result["error"]
        return result

    def index(files, database):
        subprocess.run([app / "Contents/MacOS/wx", "--index", database, "scan", files], check=True)

    major = int(platform.mac_ver()[0].split(".")[0])
    visual = work / "样本"
    subprocess.run([sys.executable, Path(__file__).with_name("make_fixture.py"), visual, "--visual"], check=True)
    if major >= 14:
        index(visual, work / "visual.db")
    for name in ("Coding", "coding-draft", "older-coding"):
        (visual / name).mkdir()
    for i in range(1550):
        (visual / f"项目索引-{i:04}.txt").touch()
    index(visual, work / "classic.db")
    pictures = work / "screens"
    extra = ["--classic-screens", pictures] if major >= 14 else []
    launch("classic", "--index", work / "classic.db", "--classic-check", work / "classic.json", *extra)
    assert report(work / "classic.json")["rows"] == 3
    if major < 14:
        print("PASS: classic window on", platform.mac_ver()[0])
        return
    for name in ("light", "dark", "marked", "compact", "restored", "help", "fuzzy", "empty"):
        assert (pictures / f"classic-{name}.png").stat().st_size > 0
    print("PASS: classic window, paging, composition, selection, layout", flush=True)
    window = work / "window"
    launch("modern", "--index", work / "visual.db", "--ui-check", window)
    if (window / "error.txt").exists():
        raise RuntimeError((window / "error.txt").read_text())
    ui = json.loads((window / "ui-check.json").read_text())
    fields = json.loads((window / "field-geometry.json").read_text())
    assert len(ui) >= 30 and len(fields) >= 8
    offset = max(abs(item["inkOffsetPt"]) for item in fields)
    contrast = min(item["textContrast"] for item in fields)
    print(f"Modern: {len(ui)} checks, {len(fields)} field states, max offset {offset:.2f}pt, "
          f"min contrast {contrast:.2f}", flush=True)
    assert offset <= 1 and contrast >= 4.5
    launch("features", "--feature-check", work / "features.json")
    features = report(work / "features.json")["checks"]
    print(f"PASS: {len(features)} feature checks on macOS {platform.mac_ver()[0]}")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="evgui.", dir="/private/tmp") as directory:
        check(Path(sys.argv[1]).resolve(strict=True), Path(directory))
