#!/bin/bash
# Builds the separate GPL-3.0-or-later dictation helper from a pinned tinyasr revision.
set -euo pipefail
cd "$(dirname "$0")/.."
output="$1"
revision=39021c5372df3d311c9968583c60331e03ab097b
source=Vendor/tinyasr
command -v cargo >/dev/null || { echo "Install Rust to build tinyasr: https://rustup.rs" >&2; exit 1; }
if [[ ! -d "$source/.git" ]]; then
  # The repository also holds over a gigabyte of models. Fetch only the code.
  git clone --quiet --filter=blob:none --no-checkout --depth 1 https://github.com/dkaraush/tinyasr "$source"
  git -C "$source" sparse-checkout set --no-cone /src /include /Cargo.toml /README.md /LICENSE
fi
if [[ "$(git -C "$source" rev-parse HEAD)" != "$revision" || ! -f "$source/Cargo.toml" ]]; then
  git -C "$source" fetch --quiet --filter=blob:none --depth 1 origin "$revision"
  git -C "$source" checkout --quiet --detach "$revision"
fi
MACOSX_DEPLOYMENT_TARGET=27.0 cargo build --quiet --release --features c-api \
  --manifest-path "$source/Cargo.toml" --target aarch64-apple-darwin --target-dir "$source/target"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx27.0 \
  Models/ModelManifest.swift Services/{Localization,InferenceProcess}.swift Helper/TinyASRMain.swift \
  -import-objc-header Helper/TinyASR-Bridging.h -I "$source/include" -Xcc -I"$source/include" \
  "$source/target/aarch64-apple-darwin/release/libtinyasr.a" -lz -o "$output"
strip -S "$output"
codesign --force --sign - --identifier local.fnota.tinyasr "$output"
