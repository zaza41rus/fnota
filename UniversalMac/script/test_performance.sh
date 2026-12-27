#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist.noindex/test-worker/{MacOS,Frameworks}
app="dist.noindex/fnota.app/Contents"
cp "$app"/Frameworks/*.dylib dist.noindex/test-worker/Frameworks/
cp "$app/MacOS/fnota-speech-worker" "$app/MacOS/fnota-inference" dist.noindex/test-worker/MacOS/
say -v Milena -o dist.noindex/probe.aiff 'Сегодня мы проверяем распознавание русской речи. Текст должен появляться во время записи. После небольшой паузы продолжаем говорить. Проверяем последние слова. Конец проверки.'
cp Services/TranslationEngine.swift dist.noindex/TranslationEngine.swift
echo 'extension LocalTranslationEngine { func emptyForTest()->Bool { worker == nil && retirement == nil } }' >>dist.noindex/TranslationEngine.swift
lib="$PWD/Vendor/sherpa-onnx-gigaam-preview-osx-arm64/lib"
clang -O2 -c NativeCore/NativeBridge.c -o dist.noindex/speech.o
clang++ -O2 -w -std=c++17 -c NativeCore/TranslationBridge.cc -I Vendor/CTranslate2-4.8.3/include -I Vendor/sentencepiece-0.2.1/src -o dist.noindex/translation.o
swiftc -O -D FNOTA_ISOLATED Services/InferenceProcess.swift Models/ModelManifest.swift Models/InferenceChunks.swift Services/{Localization,SpeechEngine,BPETokenizer}.swift dist.noindex/TranslationEngine.swift Tests/PerformanceSmoke.swift -import-objc-header NativeCore/include/NativeBridge.h dist.noindex/{speech,translation}.o Vendor/native-libs/libsentencepiece.a dist.noindex/fnota.app/Contents/Frameworks/libctranslate2.4.8.3.dylib -L "$lib" -lsherpa-onnx-c-api -lc++ -Xlinker -rpath -Xlinker "$PWD/dist.noindex/fnota.app/Contents/Frameworks" -o dist.noindex/test-worker/MacOS/bench
root="$HOME/Library/Application Support/UniversalMac/Models"
for folder in "$root"/Translation/*/; do
 if [[ "$(plutil -extract from_code raw "$folder/metadata.json")" == en && "$(plutil -extract to_code raw "$folder/metadata.json")" == ru ]]; then
  exec dist.noindex/test-worker/MacOS/bench "$root" "$folder"
 fi
done
echo "Install the English to Russian model first" >&2
exit 1
