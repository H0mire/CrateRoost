#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.build.XXXXXXXX")
trap 'rm -r "$stage"' EXIT
app="$stage/CrateRoost.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/AppIcon.iconset"
cp "$bin/CrateRoost" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/CrateRoost"
cp Resources/Info.plist "$app/Contents/"
swift scripts/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --sign "${CODE_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --verbose "$app"
if [[ -e dist/CrateRoost.app ]]; then mv dist/CrateRoost.app "$stage/previous.app"; fi
mv "$app" dist/CrateRoost.app
printf 'Built %s/dist/CrateRoost.app\n' "$PWD"
