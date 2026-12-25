#!/bin/bash
# Signs the Windows installer and writes its update feed. Runs after scripts/package.sh, which fetches Sparkle's tools.
# Usage: SPARKLE_PRIVATE_KEY=... scripts/windows-release.sh <version> <download-url-prefix>
# Reads dist/windows/NetMet.msi, writes dist/release/NetMet.msi and dist/release/appcast-windows.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

key=$SPARKLE_PRIVATE_KEY
unset SPARKLE_PRIVATE_KEY
if [ "$(swift scripts/public-key.swift <<< "$key")" != "$(cat windows/update-key.txt)" ]; then
    echo "::error::SPARKLE_PRIVATE_KEY does not match windows/update-key.txt. Installed apps would reject this update."
    exit 1
fi
cp dist/windows/NetMet.msi dist/release/NetMet.msi
signature=$(.build/artifacts/sparkle/Sparkle/bin/sign_update -p --ed-key-file - dist/release/NetMet.msi <<< "$key")
scripts/windows-appcast.sh "$1" "${2}NetMet.msi" dist/release/NetMet.msi "$signature" > dist/release/appcast-windows.xml
