#!/bin/bash
# Usage: test_tinyasr.sh path/to/fnota.app. Downloads the model (about 75 MB).
set -euo pipefail
app="$(cd "$1" && pwd)/Contents"
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/fnota-tinyasr.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp"/{MacOS,Frameworks}
cp "$app"/Frameworks/*.dylib "$tmp/Frameworks/"
cp "$app/MacOS/fnota-tinyasr" "$tmp/MacOS/"
clang -O2 -c NativeCore/NativeBridge.c -o "$tmp/speech.o"
swiftc -swift-version 6 -parse-as-library -D FNOTA_ISOLATED Models/{ModelManifest,InferenceChunks,CaptionText}.swift \
  Services/{Localization,SystemAudio,InferenceProcess,AppleSpeech,FormatAdapter,ModelStore,SpeechEngine}.swift Tests/TinyASRSmoke.swift \
  -import-objc-header NativeCore/include/NativeBridge.h "$tmp/speech.o" \
  -L "$app/Frameworks" -lsherpa-onnx-c-api -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$tmp/MacOS/smoke"
"$tmp/MacOS/smoke"
