#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="1.0.0"
APP="$ROOT/build/CodexGlassTheme.app"
DIST="$ROOT/dist"
ZIP="$DIST/CodexGlassTheme-v$VERSION-macos-universal.zip"

bash "$ROOT/scripts/build.sh"

rm -rf "$DIST"
mkdir -p "$DIST"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd "$DIST" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
(cd "$DIST" && shasum -a 256 -c "$(basename "$ZIP").sha256")
ls -lh "$DIST"
