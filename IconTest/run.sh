#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for s in *.iconset; do
  n=${s%.iconset}; a="/tmp/t/$n.app/Contents"; mkdir -p "$a/MacOS" "$a/Resources"
  cp /bin/echo "$a/MacOS/NetMet"; cp ../Info.plist "$a/"
  plutil -replace CFBundleIdentifier -string "test.netmet.v${n%%-*}" "$a/Info.plist"
  iconutil --convert icns --output "$a/Resources/AppIcon.icns" "$s"
  codesign --force --sign - "/tmp/t/$n.app" 
done
swift show.swift
base64 -i /tmp/t/out.png
