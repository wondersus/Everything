#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
./scripts/build.sh
cargo test --workspace --release --locked --no-fail-fast
app="${EVERYTHING_BUILD_DIR:-$PWD/build}/Everything.app"
native="$app/Contents/MacOS"
python3 Tests/interchange.py "$native/wx"
python3 Tests/watch.py "$native/wx"
python3 Tests/privacy_scope.py "$native/wx"
python3 Tests/personal_scope_open.py "$app"
python3 Tests/live_profile.py "$app"
work=$(mktemp -d -t everything-window-check)
python3 Tests/make_fixture.py "$work/样本资料库" --visual
"$native/wx" --index "$work/visual.db" scan "$work/样本资料库"
# Use the normal LaunchServices activation path for keyboard and window checks.
open -n -W "$app" --args --icon-check "$work/icon.json"
open -n -W "$app" --args --index "$work/visual.db" --ui-check "$work/window"
python3 - "$work/window" <<'PY'
from pathlib import Path
import json,sys
path=Path(sys.argv[1]);error=path/"error.txt"
if error.exists():raise SystemExit(error.read_text())
icon=json.loads((path.parent/"icon.json").read_text())
assert icon["error"] is None and len(icon["checks"]) == 2, icon
print("PASS • Native app icon matches the system-rendered bundle icon")
checks=json.loads((path/"ui-check.json").read_text())
states={item["state"]: item for item in json.loads((path/"field-geometry.json").read_text())}
required={"light-empty", "focused-Chinese", "unfocused-Chinese", "dark-inspector-focused",
          "dark-inspector-idle", "high-contrast-mixed", "compact-long-query", "events-placeholder"}
assert required <= states.keys(), required - states.keys()
assert all(abs(states[key]["inkOffsetPt"]) <= 1 and states[key]["textContrast"] >= 4.5 for key in required)
assert all((path / name).is_file() for name in ("pinyin-marked.png", "pinyin-marked-dark.png"))
assert len(checks)>=21
print(f"PASS • {len(checks)} native window checks. Screenshots at {path}")
PY
open -n -W "$app" --args --feature-check "$work/features.json"
python3 - "$work/features.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
if report["error"]: raise SystemExit(report["error"])
print("PASS •",len(report["checks"]),"native feature checks")
PY
mkdir -p "$work/classic/Coding" "$work/classic/older-coding" "$work/classic/coding-draft"
"$native/wx" --index "$work/classic.db" scan "$work/classic"
open -n -W "$app" --args --index "$work/classic.db" --classic-check "$work/classic.json"
cat > "$work/classic.efu" <<'EOF'
Filename,Size,Date Modified,Date Created,Attributes
C:\Fixture\Coding,,,,16
C:\Fixture\older-coding,,,,16
C:\Fixture\coding-draft,,,,16
EOF
open -n -W "$app" --args --index "$work/classic.efu" --classic-check "$work/classic-catalog.json"
python3 - "$work/classic.json" "$work/classic-catalog.json" <<'PY'
import json,sys
for path in sys.argv[1:]:
    with open(path) as file:
        report=json.load(file)
    assert report["error"] is None and report["rows"] == 3, report
print("PASS • AppKit window, native and Windows directory ordering, and offline file action guard")
PY
xcrun vtool -show-build "$native/Everything"
codesign --verify --deep --strict "$app"
python3 Tests/release_contract.py --app "$app"
