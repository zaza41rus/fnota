#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${FNOTA_BUILD_DIR:-"$ROOT_DIR/dist.noindex"}"
RELEASE_DIR="${FNOTA_RELEASE_DIR:-"$ROOT_DIR/release"}"
APP="$BUILD_DIR/fnota + Codex Stats.app"
ARCHIVE_NAME=fnota-codex-stats-0.1.0-arm64.zip

codesign --verify --deep --strict "$APP"
mkdir -p "$RELEASE_DIR"
STAGE="$(mktemp -d "$RELEASE_DIR/.package.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto -c -k --keepParent "$APP" "$STAGE/$ARCHIVE_NAME"
mv "$STAGE/$ARCHIVE_NAME" "$RELEASE_DIR/$ARCHIVE_NAME"
(
  cd "$RELEASE_DIR"
  shasum -a 256 "$ARCHIVE_NAME" > SHA256SUMS.txt
)
echo "$RELEASE_DIR/$ARCHIVE_NAME"
