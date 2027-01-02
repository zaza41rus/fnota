#!/bin/bash
set -euo pipefail
MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${FNOTA_BUILD_DIR:-"$ROOT_DIR/dist.noindex"}"
DERIVED_DATA="$BUILD_DIR/DerivedData"
APP_NAME="fnota.app"
EXECUTABLE="FnotaCodexStats"
CONFIGURATION="${FNOTA_CONFIGURATION:-Debug}"
APP="$BUILD_DIR/$APP_NAME"
xcodebuild -project "$ROOT_DIR/UniversalMac.xcodeproj" -scheme UniversalMac -configuration "$CONFIGURATION" 'OTHER_SWIFT_FLAGS=$(inherited) -D FNOTA_ISOLATED' -derivedDataPath "$DERIVED_DATA" build > "$ROOT_DIR/build.log" 2>&1 || { tail -20 "$ROOT_DIR/build.log"; grep -A4 "error:" "$ROOT_DIR/build.log" | head -60; exit 1; }
mkdir -p "$(dirname "$APP")"
rm -rf "$APP"
ditto "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME" "$APP"
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
# Xcode has no build setting for this key, and without it macOS silences system audio.
plutil -replace NSAudioCaptureUsageDescription -string "Recognizes speech that this Mac plays to show subtitles. Audio stays on your Mac." "$APP/Contents/Info.plist"
cp "$ROOT_DIR"/Vendor/sherpa-onnx-gigaam-preview-osx-arm64/lib/{libsherpa-onnx-c-api.dylib,libonnxruntime.dylib} "$APP/Contents/Frameworks/"
cp "$ROOT_DIR/Vendor/native-libs/libctranslate2.4.8.3.dylib" "$APP/Contents/Frameworks/"
install_name_tool -id @rpath/libctranslate2.4.8.3.dylib "$APP/Contents/Frameworks/libctranslate2.4.8.3.dylib"
install_name_tool -change /DLC/ctranslate2/.dylibs/libctranslate2.4.8.3.dylib @rpath/libctranslate2.4.8.3.dylib "$APP/Contents/MacOS/$EXECUTABLE"
# Keep only bundle and system dependency lookups in a distributable app.
for lib in "$APP/Contents/Frameworks/"*.dylib; do
  while IFS= read -r path; do
    case "$path" in
      /*) install_name_tool -delete_rpath "$path" "$lib" ;;
    esac
  done < <(otool -l "$lib" | awk '/LC_RPATH/{found=1;next} found && /path /{sub(/^[[:space:]]*path /,"");sub(/ \(offset.*$/,"");print;found=0}')
done
rsync -a --exclude='._*' --exclude='.DS_Store' "$ROOT_DIR/Resources/" "$APP/Contents/Resources/"
ICON_OUTPUT="$(mktemp -d "$BUILD_DIR/.fnota-app-icon.XXXXXX")"
xcrun actool --compile "$ICON_OUTPUT" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 27.0 --target-device mac \
  --output-partial-info-plist "$ICON_OUTPUT/Info.plist" "$ROOT_DIR/AppIcon.icon"
cp "$ICON_OUTPUT/Assets.car" "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist"
rm -r "$ICON_OUTPUT"
bash "$ROOT_DIR/script/build_inference.sh" "$APP"
bash "$ROOT_DIR/script/build_tinyasr.sh" "$APP/Contents/MacOS/fnota-tinyasr"
bash "$ROOT_DIR/script/build_speech_worker.sh" "$APP/Contents/MacOS/fnota-speech-worker"
swiftc -O "$ROOT_DIR/Helper/LeasePolicy.swift" "$ROOT_DIR/Helper/main.swift" -o "$APP/Contents/Resources/fnota-lid-helper"
if [[ "$CONFIGURATION" == Release ]]; then
  strip -S "$APP/Contents/MacOS/$EXECUTABLE" "$APP/Contents/Resources/fnota-lid-helper"
fi
codesign --force --sign - --identifier local.fnota.lid "$APP/Contents/Resources/fnota-lid-helper"
# Models are managed in Application Support and downloaded through Settings.
rm -rf "$APP/Contents/Resources/Models"
for lib in "$APP/Contents/Frameworks/"*.dylib; do codesign --force --sign - "$lib"; done
codesign --force --sign - --requirements '=designated => identifier "local.safarilocalru.UniversalMac.CodexStats"' --identifier local.safarilocalru.UniversalMac.CodexStats "$APP"
if [[ "$MODE" != --build-only ]]; then pkill -x "$EXECUTABLE" >/dev/null 2>&1 || true; fi
case "$MODE" in
 --build-only) echo "$APP" ;;
 --debug) lldb -- "$APP/Contents/MacOS/$EXECUTABLE" ;;
 --logs|--telemetry) open -n "$APP"; /usr/bin/log stream --info --style compact --predicate 'process == "FnotaCodexStats"' ;;
 --verify) open -n "$APP"; sleep 1; pgrep -x "$EXECUTABLE" >/dev/null ;;
 run) open -n "$APP" ;;
 *) echo 'Usage: build_and_run.sh [--build-only|--debug|--logs|--telemetry|--verify]'; exit 2 ;;
esac
