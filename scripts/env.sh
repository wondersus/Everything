# Sourced by the build and test entry points from the project root.
export MACOSX_DEPLOYMENT_TARGET=11.0
# Keep the metadata sections of Rust procedural macro dylibs on Apple linkers.
export CARGO_PROFILE_RELEASE_STRIP=none
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
everything_sdk="$(xcrun --sdk macosx --show-sdk-version)"
case "$everything_sdk" in
  27.*) ;;
  *) echo "A macOS 27 SDK is required. Selected SDK is $everything_sdk." >&2; exit 1 ;;
esac
if [ -x "$PWD/.toolchains/cargo/bin/cargo" ]; then
  export CARGO_HOME="$PWD/.toolchains/cargo"
  export RUSTUP_HOME="$PWD/.toolchains/rustup"
  export PATH="$CARGO_HOME/bin:$PATH"
fi
if ! command -v cargo >/dev/null; then
  echo "Install the pinned project-local toolchain with ./scripts/bootstrap-rust.sh" >&2
  exit 1
fi
