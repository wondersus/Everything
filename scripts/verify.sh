#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
./scripts/build.sh
cargo test --workspace --release --locked --no-fail-fast
native="$PWD/build/Everything.app/Contents/MacOS"
python3 Tests/interchange.py "$native/wx"
python3 Tests/watch.py "$native/wx"
python3 Tests/live_profile.py "$PWD/build/Everything.app"
work=$(mktemp -d -t everything-window-check)
python3 Tests/make_fixture.py "$work/样本资料库" --visual
"$native/wx" --index "$work/visual.db" scan "$work/样本资料库"
"$native/Everything" --index "$work/visual.db" --ui-check "$work/window"
python3 - "$work/window" <<'PY'
from pathlib import Path
import json,sys
path=Path(sys.argv[1]);error=path/"error.txt"
if error.exists():raise SystemExit(error.read_text())
checks=json.loads((path/"ui-check.json").read_text())
assert len(checks)>=15
print(f"PASS • {len(checks)} native window checks. Screenshots at {path}")
PY
"$native/Everything" --feature-check "$work/features.json"
python3 - "$work/features.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
if report["error"]: raise SystemExit(report["error"])
print("PASS •",len(report["checks"]),"native feature checks")
PY
xcrun vtool -show-build "$native/Everything"
codesign --verify --strict "$PWD/build/Everything.app"
python3 Tests/release_contract.py --app "$PWD/build/Everything.app"
