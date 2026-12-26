#!/bin/bash
# Builds a signed release into dist/release: NetMet.dmg for people, NetMet.zip and appcast.xml for updates.
# Usage: SPARKLE_PRIVATE_KEY=... scripts/package.sh <version> <download-url-prefix>
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the private key out of the environment of the build.
key=$SPARKLE_PRIVATE_KEY
unset SPARKLE_PRIVATE_KEY
SPARKLE_PUBLIC_KEY=$(swift scripts/public-key.swift <<< "$key")
VERSION=$1 SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY ./build.sh
codesign --verify --strict dist/NetMet.app
rm -rf dist/release
mkdir -p dist/release
ditto -c -k --keepParent dist/NetMet.app dist/release/NetMet.zip
.build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - --download-url-prefix "$2" \
    -o dist/release/appcast.xml dist/release <<< "$key"
grep -q 'sparkle:edSignature=' dist/release/appcast.xml
# SURequireSignedFeed in Info.plist makes generate_appcast sign the feed as well. Installed
# apps refuse one without a valid signature, so nothing may change the file from here on.
.build/artifacts/sparkle/Sparkle/bin/sign_update --verify --ed-key-file - dist/release/appcast.xml <<< "$key"

# Added after the appcast, which must list only the zip.
staging=$(mktemp -d)
ditto dist/NetMet.app "$staging/NetMet.app"
ln -s /Applications "$staging/Applications"
for attempt in 1 2 3; do # hdiutil sometimes fails with "Resource busy".
    hdiutil create -volname NetMet -srcfolder "$staging" -format UDZO -ov dist/release/NetMet.dmg && break
    [ "$attempt" -lt 3 ] || exit 1
    sleep 5
done
rm -rf "$staging"
hdiutil verify -quiet dist/release/NetMet.dmg
