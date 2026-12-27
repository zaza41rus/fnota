#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/fnota-inference.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
clang -O2 -c NativeCore/NativeBridge.c -o "$tmp/speech.o"
clang++ -O2 -w -std=c++17 -c NativeCore/TranslationBridge.cc -I Vendor/CTranslate2-4.8.3/include -I Vendor/sentencepiece-0.2.1/src -o "$tmp/translation.o"
swiftc -O -D FNOTA_INFERENCE_HELPER Models/ModelManifest.swift Models/InferenceChunks.swift Services/{Localization,SpeechEngine,TranslationEngine,BPETokenizer,InferenceProcess}.swift Helper/InferenceMain.swift \
 -import-objc-header NativeCore/include/NativeBridge.h "$tmp/speech.o" "$tmp/translation.o" \
 Vendor/native-libs/libsentencepiece.a "$app/Contents/Frameworks/libctranslate2.4.8.3.dylib" \
 -L "$app/Contents/Frameworks" -lsherpa-onnx-c-api -lc++ -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
 -o "$app/Contents/MacOS/fnota-inference"
codesign --force --sign - --identifier local.fnota.inference "$app/Contents/MacOS/fnota-inference"
