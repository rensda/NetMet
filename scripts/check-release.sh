#!/bin/bash
# Stops a release that installed apps would never get: one whose version is not
# higher than the latest release, or that is signed with a different key.
# Usage: scripts/check-release.sh <version>   (after scripts/package.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

latest=$(gh release list --exclude-drafts --limit 100 --json tagName --jq '.[].tagName' | sed -n 's/^v//p' | sort -V | tail -1)
if [ -z "$latest" ]; then
    echo "This is the first release."
    exit 0
fi
if [ "$latest" = "$1" ] || [ "$(printf '%s\n' "$latest" "$1" | sort -V | tail -1)" != "$1" ]; then
    echo "::error::Version $1 must be higher than $latest."
    exit 1
fi

work=$(mktemp -d)
gh release download "v$latest" --pattern NetMet.zip --dir "$work"
ditto -x -k "$work/NetMet.zip" "$work"
old=$(plutil -extract SUPublicEDKey raw "$work/NetMet.app/Contents/Info.plist")
new=$(plutil -extract SUPublicEDKey raw dist/NetMet.app/Contents/Info.plist)
if [ "$old" != "$new" ]; then
    echo "::error::SPARKLE_PRIVATE_KEY differs from the key of $latest. Installed apps would reject this update."
    exit 1
fi
