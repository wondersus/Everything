#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${EVERYTHING_BUILD_DIR:-build}"
if [[ ! -x "$out/Everything.app/Contents/MacOS/Everything" ]]; then ./scripts/build.sh; fi
out="$(cd "$out" && pwd)"
app="$out/Everything.app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
arch=$(lipo -archs "$app/Contents/MacOS/Everything" | tr ' ' '-')
scratch=$(mktemp -d -t everything-package)
mountdir="$scratch/mounted"
trap 'if mount | grep -Fq " on $mountdir "; then hdiutil detach "$mountdir" -quiet; fi; rm -rf "$scratch"' EXIT
mkdir "$scratch/image" "$mountdir"
ditto "$app" "$scratch/image/Everything.app"
ln -s /Applications "$scratch/image/Applications"
target="$out/Everything-$version-$arch.dmg"
# Finish writing the filesystem before compressing its final blocks.
hdiutil create -quiet -volname "Everything" -format UDRO -srcfolder "$scratch/image" "$scratch/filesystem.dmg"
hdiutil convert -quiet "$scratch/filesystem.dmg" -format ULMO -o "$scratch/package.dmg"
hdiutil verify -quiet "$scratch/package.dmg"
hdiutil attach -nobrowse -readonly -mountpoint "$mountdir" -quiet "$scratch/package.dmg"
codesign --verify --strict "$mountdir/Everything.app"
"$mountdir/Everything.app/Contents/MacOS/wx" --version
hdiutil detach -quiet "$mountdir"
mv -f "$scratch/package.dmg" "$target"
shasum -a 256 "$target"
