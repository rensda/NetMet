#!/bin/bash
# Builds dist/NetMet.app for Apple Silicon.
# Releases also set VERSION and SPARKLE_PUBLIC_KEY; without the key the app has no update function.
set -euo pipefail
cd "$(dirname "$0")"

# Only the exact revision in Package.resolved, which the security scan has checked.
swift build -c release --arch arm64 --product NetMet --force-resolved-versions
bin=$(swift build -c release --arch arm64 --force-resolved-versions --show-bin-path)
app=dist/NetMet.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$bin/NetMet" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
# The PNGs up to 64 pixels are drawn from Icon/icon-small.svg, the others from Icon/icon.svg.
# There is no 16x16 or 32x32 at 1x: macOS 26 puts a gray frame around the icon if there is.
iconutil --convert icns --output "$app/Contents/Resources/AppIcon.icns" Icon/AppIcon.iconset
# Sparkle's license requires its text to come with every copy.
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cp .build/checkouts/Sparkle/LICENSE "$app/Contents/Resources/LICENSE-Sparkle.txt"
# So do the licenses of the icons.
cp licenses/icons.txt "$app/Contents/Resources/LICENSE-Icons.txt"
ditto --arch arm64 "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"

plist="$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${VERSION:-0.0.0}" "$plist"
plutil -replace CFBundleVersion -string "${VERSION:-0.0.0}" "$plist"
if [ -n "${SPARKLE_PUBLIC_KEY:-}" ]; then
    plutil -replace SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
fi

# Sparkle's XPC services are only needed by sandboxed apps. Sign from the inside out.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
codesign --force --sign - "$sparkle/Versions/B/Autoupdate"
codesign --force --sign - "$sparkle/Versions/B/Updater.app"
codesign --force --sign - "$sparkle"
codesign --force --sign - "$app"
echo "Built $app"
