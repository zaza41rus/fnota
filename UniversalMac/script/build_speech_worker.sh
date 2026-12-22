#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
clang -O2 Helper/SpeechWorker.c NativeCore/NativeBridge.c \
  -L Vendor/sherpa-onnx-gigaam-preview-osx-arm64/lib -lsherpa-onnx-c-api \
  -Wl,-rpath,@executable_path/../Frameworks -o "$1"
codesign --force --sign - --identifier local.fnota.speech-worker "$1"
