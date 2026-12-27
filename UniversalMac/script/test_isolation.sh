#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${FNOTA_TEST_APP:-$PWD/dist.noindex/fnota.app}/Contents"
codesign --verify --deep --strict "${app%/Contents}"
work="$(mktemp -d "$PWD/dist.noindex/isolation.XXXXXX")"
mkdir "$work"/{MacOS,Frameworks}
cp "$app"/Frameworks/*.dylib "$work/Frameworks/"
cp "$app/MacOS/fnota-inference" "$work/MacOS/"
root="$HOME/Library/Application Support/UniversalMac/Models"
model="$root/gigaam-v4-ctc-int8"
for d in "$root"/Translation/*/; do
 if [[ "$(plutil -extract from_code raw "$d/metadata.json")" == en && "$(plutil -extract to_code raw "$d/metadata.json")" == ru ]]; then
  translation="$d"; break
 fi
done
: "${translation:?Install English to Russian translation first}"
audio="${1:-$PWD/dist.noindex/probe.aiff}"
test -s "$audio"
clang -O2 -c NativeCore/NativeBridge.c -o "$work/speech.o"
for test in IsolationSmoke IsolationRecoverySmoke; do
 swiftc -O -D FNOTA_ISOLATED Services/InferenceProcess.swift Models/ModelManifest.swift Models/InferenceChunks.swift \
  Services/{Localization,SpeechEngine,TranslationEngine,BPETokenizer}.swift "Tests/$test.swift" \
  -import-objc-header NativeCore/include/NativeBridge.h "$work/speech.o" \
  -L "$app/Frameworks" -lsherpa-onnx-c-api -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$work/MacOS/$test"
 "$work/MacOS/$test" "$model" "$translation" "$audio" "$work/results.json"
 if [[ "$test" == IsolationSmoke && -n "${2:-}" ]]; then
  cmp "$2" "$work/results.json"; echo "PASS exact baseline match"
 fi
done
echo "Results: $work"
