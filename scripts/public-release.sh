#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
out="$PWD/build/release"
mkdir -p "$out"
if ! git diff --quiet HEAD --; then
  echo "Commit the source changes before exporting the release." >&2
  exit 1
fi
source_name="Everything-$version-source.tar.gz"
git archive --format=tar --prefix="Everything-$version/" HEAD | gzip -n > "$out/$source_name.tmp"
if tar -tzf "$out/$source_name.tmp" | awk '/\/(design|Resources\/Fonts)\/|\.ttf$/ {found=1} END {exit !found}'; then
  echo "Private design inputs were found in the source archive." >&2
  exit 1
fi
mv "$out/$source_name.tmp" "$out/$source_name"
export EVERYTHING_BUILD_DIR="$out"
export EVERYTHING_BUNDLE_FONTS=0
./scripts/build.sh
python3 Tests/interchange.py "$out/Everything.app/Contents/MacOS/wx"
python3 Tests/release_contract.py --app "$out/Everything.app" --source "$out/$source_name" --public
./scripts/package.sh
arch=$(lipo -archs "$out/Everything.app/Contents/MacOS/Everything" | tr ' ' '-')
(cd "$out" && shasum -a 256 "Everything-$version-$arch.dmg" "$source_name" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
python3 scripts/publish-github.py --prepare-only
