#!/bin/bash
# Builds dist/NetMet.app for Apple Silicon.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64
app=dist/NetMet.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --arch arm64 --show-bin-path)/NetMet" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
echo "Built $app"
