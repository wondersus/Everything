#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
base="$PWD/build/release"
out="$base/$version"
source_name="Everything-$version-source.tar.gz"
mkdir -p "$base"
checkout=$(python3 scripts/public_history.py)
scratch=$(mktemp -d "$base/.stage-$version.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
git -C "$checkout" archive --format=tar --prefix="Everything-$version/" "v$version" | gzip -n > "$scratch/$source_name"
if [[ -d "$out" ]]; then
  cmp "$scratch/$source_name" "$out/$source_name"
  (cd "$out" && shasum -a 256 -c SHA256SUMS)
  python3 Tests/release_contract.py --app "$out/Everything.app" --source "$out/$source_name" --public
  echo "$out"
  exit 0
fi
export EVERYTHING_BUILD_DIR="$scratch" EVERYTHING_BUNDLE_FONTS=0
./scripts/build.sh
python3 Tests/interchange.py "$scratch/Everything.app/Contents/MacOS/wx"
python3 Tests/release_contract.py --app "$scratch/Everything.app" --source "$scratch/$source_name" --public
./scripts/package.sh
arch=$(lipo -archs "$scratch/Everything.app/Contents/MacOS/Everything" | tr ' ' '-')
(cd "$scratch" && shasum -a 256 "Everything-$version-$arch.dmg" "$source_name" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
python3 - "$scratch" "$out" <<'PY'
import os, sys
os.rename(sys.argv[1], sys.argv[2])
PY
echo "$out"
