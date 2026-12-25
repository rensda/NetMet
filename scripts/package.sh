#!/bin/bash
# Builds a signed release into dist/release: NetMet.zip and appcast.xml.
# Usage: SPARKLE_PRIVATE_KEY=... scripts/package.sh <version> <download-url-prefix>
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_PUBLIC_KEY=$(swift scripts/public-key.swift <<< "$SPARKLE_PRIVATE_KEY")
VERSION=$1 SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY ./build.sh
rm -rf dist/release
mkdir -p dist/release
ditto -c -k --keepParent dist/NetMet.app dist/release/NetMet.zip
.build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - --download-url-prefix "$2" \
    -o dist/release/appcast.xml dist/release <<< "$SPARKLE_PRIVATE_KEY"
grep -q 'sparkle:edSignature=' dist/release/appcast.xml
