#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$(cd "${1:-build/Everything.app}" && pwd)"
work="$(mktemp -d /private/tmp/everything-properties.XXXXXX)"
trap 'rm -rf "$work"' EXIT
export EVERYTHING_PROFILE="$work/profile"
src=Sources/EverythingMacNative
lib="$app/Contents/Frameworks"
xcrun swiftc -swift-version 5 -Onone -g "$src/ResultPages.swift" Tests/ResultPagesProperties.swift -o "$work/pages"
"$work/pages"
xcrun swiftc -swift-version 5 -Onone -g -target arm64-apple-macos12 -I Sources/CNative \
  -L "$lib" -leverything_native -Xlinker -rpath -Xlinker "$lib" \
  "$src"/{NativeIndex,ResultPages,RowDelivery,SearchState,PersonalFolderAccess,IndexLocation}.swift \
  Tests/{SearchRefreshProperties,EngineProperties}.swift -o "$work/properties"
python3 - "$work" <<'PY'
import csv
from pathlib import Path
import sys

root = Path(sys.argv[1])
files = root / "sample"
files.mkdir()
with (files / "sparse.raw").open("wb") as file:
    file.truncate(1 << 30)
header = ["Filename", "Size", "Date Modified", "Date Created", "Attributes"]
with (root / "names.efu").open("w", newline="") as file:
    writer = csv.writer(file)
    writer.writerow(header)
    for i in range(643):
        text = "报告" if i < 139 else ["re\u0301sume\u0301", "A B", 'x,"y"', "📁-🧪"][i % 4]
        name = f"{text}-{i}.txt"
        (files / name).write_text(name)
        writer.writerow([f"C:\\test\\{name}", i if i % 3 else "", "", "", 16 if i % 7 == 0 else 32])
with (root / "huge.efu").open("w", newline="") as file:
    writer = csv.writer(file)
    writer.writerow(header)
    writer.writerow([r"C:\test\large.dat", 2**63, "", "", 32])
    writer.writerow([r"C:\test\ordinary.dat", 42, "", "", 32])
PY
"$app/Contents/MacOS/wx" --index "$work/local.db" scan "$work/sample"
"$work/properties" "$work/local.db" "$work/names.efu" "$work/huge.efu"
