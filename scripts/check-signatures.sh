#!/bin/bash
# Checks that installed apps will accept the updates in dist/release.
# Runs after scripts/package.sh and scripts/windows-release.sh, without the private key.
set -euo pipefail
cd "$(dirname "$0")/.."

check() { # <feed> <file>
    signatures=$(grep -oE 'sparkle:edSignature="[^"]+"' "dist/release/$1" | cut -d '"' -f 2)
    [ "$(wc -l <<< "$signatures" | tr -d ' ')" = 1 ] || { echo "::error::$1 must offer exactly one update."; exit 1; }
    swift scripts/check-signatures.swift "$(cat windows/update-key.txt)" "$signatures" "dist/release/$2"
}
check appcast.xml NetMet.zip
check appcast-windows.xml NetMet.msi
