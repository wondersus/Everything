#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
# Keep multiple codegen units in the search engine for snapshot load speed.
CARGO_PROFILE_RELEASE_LTO=thin CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
  cargo build --config 'profile.release.package.search-cache.codegen-units=16' \
    --locked --release -p everything-native --lib
engine="$PWD/target/release/libeverything_native.dylib"
# SwiftPM does not track libraries passed through the linker's search path.
if [[ "$engine" -nt .build/native/release/Everything ]]; then
  rm -f .build/native/release/Everything
fi
swift build --build-system native --scratch-path .build/native -c release -Xswiftc -Osize --sdk "$SDKROOT" \
  -Xlinker -L -Xlinker "$PWD/target/release" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
out="${EVERYTHING_BUILD_DIR:-build}"
app="$out/Everything.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
xcrun strip -S -x -o "$app/Contents/Frameworks/libeverything_native.dylib" "$engine"
xcrun strip -S -x -o "$app/Contents/MacOS/Everything" .build/native/release/Everything
xcrun clang -Os -arch arm64 -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" -isysroot "$SDKROOT" \
  Sources/CNative/wx_main.c "$engine" -Wl,-rpath,@executable_path/../Frameworks -o "$app/Contents/MacOS/wx"
cp Resources/Info.plist "$app/Contents/"
# Ship offline help and attribution. Developer guides, benchmark fixtures and
# historical screenshots live in the matching source archive. Clean an older
# incremental build without removing any unrelated resources.
resources="$app/Contents/Resources"
rm -f "$resources"/{RELEASE,RESOURCES,LIQUID_GLASS_GUIDE,COMPATIBILITY,VALIDATION,CONTRIBUTING}.md \
  "$resources"/{ui-measurements,search-ui-iterations,benchmarks}.json \
  "$resources"/images/{light,dark,compact,advanced,search-alignment}.png
rmdir "$resources/images" 2>/dev/null || true
cp LICENSE Resources/THIRD_PARTY_NOTICES.txt docs/{USER_GUIDE,EXAMPLES,ORIGINS,DESIGN}.md "$resources/"
cp Resources/AppIcon.icns Resources/Brand-64.png "$app/Contents/Resources/"
for localization in Resources/*.lproj; do
  plutil -lint -s "$localization"/*.strings
  ditto "$localization" "$resources/${localization##*/}"
done
font_dir="$app/Contents/Resources/Fonts"
if [[ "${EVERYTHING_BUNDLE_FONTS:-1}" == 1 && -f Resources/Fonts/Smartisan_Compact-Regular.ttf ]]; then
  mkdir -p "$font_dir"
  for face in Regular Medium Bold; do cp "Resources/Fonts/Smartisan_Compact-$face.ttf" "$font_dir/"; done
elif [[ -d "$font_dir" ]]; then
  for face in Regular Medium Bold; do rm -f "$font_dir/Smartisan_Compact-$face.ttf"; done
fi
/usr/libexec/PlistBuddy -c "Set :DTSDKName macosx$everything_sdk" "$app/Contents/Info.plist"
codesign --force --sign - "$app/Contents/Frameworks/libeverything_native.dylib"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "$app"
