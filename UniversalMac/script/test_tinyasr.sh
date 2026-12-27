#!/bin/bash
# Usage: test_tinyasr.sh path/to/fnota.app. Downloads the model (about 40 MB).
set -euo pipefail
helper="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")/Contents/MacOS/fnota-tinyasr"
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/fnota-tinyasr.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -parse-as-library -D FNOTA_ISOLATED Models/ModelManifest.swift \
  Services/{Localization,InferenceProcess,ModelStore}.swift Tests/TinyASRSmoke.swift -o "$tmp/smoke"
cp "$helper" "$tmp/"
"$tmp/smoke"
