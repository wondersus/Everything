#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "$(uname -m)" in
  arm64) platform=aarch64 ;;
  x86_64) platform=x86_64 ;;
  *) exit 1 ;;
esac
mkdir -p .toolchains
export CARGO_HOME="$PWD/.toolchains/cargo"
export RUSTUP_HOME="$PWD/.toolchains/rustup"
url="https://static.rust-lang.org/rustup/dist/$platform-apple-darwin/rustup-init"
curl -fsSL --retry 3 "$url" -o .toolchains/rustup-init
curl -fsSL --retry 3 "$url.sha256" -o .toolchains/rustup-init.sha256
(cd .toolchains && shasum -a 256 -c rustup-init.sha256)
chmod +x .toolchains/rustup-init
.toolchains/rustup-init -y --no-modify-path --profile minimal --default-toolchain nightly-2025-12-11
