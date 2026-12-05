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
# Use the normal LaunchServices activation path for keyboard and window checks.
open -n -W "$PWD/build/Everything.app" --args --index "$work/visual.db" --ui-check "$work/window"
python3 - "$work/window" <<'PY'
from pathlib import Path
import json,sys
path=Path(sys.argv[1]);error=path/"error.txt"
if error.exists():raise SystemExit(error.read_text())
checks=json.loads((path/"ui-check.json").read_text())
states={item["state"]: item for item in json.loads((path/"field-geometry.json").read_text())}
required={"light-empty", "focused-Chinese", "unfocused-Chinese", "dark-inspector-focused",
          "dark-inspector-idle", "high-contrast-mixed", "compact-long-query", "events-placeholder"}
assert required <= states.keys(), required - states.keys()
assert all(abs(states[key]["inkOffsetPt"]) <= 1 and states[key]["textContrast"] >= 4.5 for key in required)
assert len(checks)>=20
print(f"PASS • {len(checks)} native window checks. Screenshots at {path}")
PY
open -n -W "$PWD/build/Everything.app" --args --feature-check "$work/features.json"
python3 - "$work/features.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
if report["error"]: raise SystemExit(report["error"])
print("PASS •",len(report["checks"]),"native feature checks")
PY
xcrun vtool -show-build "$native/Everything"
codesign --verify --strict "$PWD/build/Everything.app"
python3 Tests/release_contract.py --app "$PWD/build/Everything.app"
