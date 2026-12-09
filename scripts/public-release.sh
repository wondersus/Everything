#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
base="$PWD/build/release"
out="$base/$version"
source_name="Everything-$version-source.tar.gz"
if [[ -d "$out" ]]; then
  python3 scripts/publish-github.py --prepare-only >/dev/null
  echo "$out"
  exit 0
fi
if git rev-parse --verify --quiet "refs/tags/v$version" >/dev/null && ! git diff --quiet "v$version" HEAD; then
  echo "Build v$version from its tagged sources, or increment the version for new sources." >&2
  exit 1
fi
mkdir -p "$base"
checkout=$(python3 scripts/public_history.py)
scratch=$(mktemp -d "$base/.stage-$version.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
git -C "$checkout" archive --format=tar --prefix="Everything-$version/" "v$version" | gzip -n -9 > "$scratch/$source_name"
export EVERYTHING_BUILD_DIR="$scratch" EVERYTHING_BUNDLE_FONTS=0
./scripts/build.sh
python3 Tests/interchange.py "$scratch/Everything.app/Contents/MacOS/wx"
python3 Tests/release_contract.py --app "$scratch/Everything.app" --source "$scratch/$source_name" --public
./scripts/package.sh
arch=$(lipo -archs "$scratch/Everything.app/Contents/MacOS/Everything" | tr ' ' '-')
dmg_name="Everything-$version-$arch.dmg"
mkdir "$scratch/attachments"
mv "$scratch/$dmg_name" "$scratch/$source_name" "$scratch/attachments/"
(cd "$scratch/attachments" && shasum -a 256 "$dmg_name" "$source_name" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
python3 - "$scratch/attachments" "$out" <<'PY'
import os, sys
os.rename(sys.argv[1], sys.argv[2])
PY
echo "$out"
