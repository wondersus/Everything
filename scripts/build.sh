#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
cargo build --locked --release -p everything-native
# SwiftPM does not track archives passed through the linker's search path.
# Invalidate only the generated executable when Rust changed since its last link.
if [[ target/release/libeverything_native.a -nt .build/native/release/Everything ]]; then
  rm -f .build/native/release/Everything
fi
swift build --build-system native --scratch-path .build/native -c release --sdk "$SDKROOT" -Xlinker -L -Xlinker "$PWD/target/release"
out="${EVERYTHING_BUILD_DIR:-build}"
app="$out/Everything.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp target/release/wx "$app/Contents/MacOS/wx"
cp .build/native/release/Everything "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE Resources/THIRD_PARTY_NOTICES.txt docs/USER_GUIDE.md docs/ORIGINS.md docs/RELEASE.md docs/RESOURCES.md docs/DESIGN.md docs/LIQUID_GLASS_GUIDE.md docs/COMPATIBILITY.md docs/VALIDATION.md docs/ui-measurements.json docs/search-ui-iterations.json docs/benchmarks.json CONTRIBUTING.md "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/images"
cp docs/images/{light,dark,compact,advanced,search-alignment}.png "$app/Contents/Resources/images/"
cp Resources/AppIcon.icns Resources/Brand-64.png "$app/Contents/Resources/"
font_dir="$app/Contents/Resources/Fonts"
if [[ "${EVERYTHING_BUNDLE_FONTS:-1}" == 1 && -f Resources/Fonts/Smartisan_Compact-Regular.ttf ]]; then
  mkdir -p "$font_dir"
  for face in Regular Medium Bold; do cp "Resources/Fonts/Smartisan_Compact-$face.ttf" "$font_dir/"; done
elif [[ -d "$font_dir" ]]; then
  for face in Regular Medium Bold; do rm -f "$font_dir/Smartisan_Compact-$face.ttf"; done
fi
/usr/libexec/PlistBuddy -c "Set :DTSDKName macosx$everything_sdk" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
