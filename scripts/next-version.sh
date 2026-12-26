#!/bin/bash
# Prints the version of the next automatic release: the latest one with its last number raised.
# Prints nothing if the app has not changed since the latest release. Needs the Git tags.
set -euo pipefail
cd "$(dirname "$0")/.."

latest=$(git tag --list | sed -nE 's/^v([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' | sort -V | tail -1)
if [ -z "$latest" ]; then
    echo "There is no release yet. Start the first one by hand." >&2
    exit 1
fi
# Everything that ends up in the app or its packages.
if git diff --quiet "v$latest" HEAD -- \
    Sources Icon Info.plist LICENSE licenses Package.swift Package.resolved build.sh \
    scripts/package.sh scripts/windows-release.sh scripts/windows-appcast.sh \
    windows ':!windows/test.ps1'; then
    echo "No change to the app since $latest." >&2
else
    status=$?
    [ "$status" = 1 ] || exit "$status"
    echo "${latest%.*}.$((${latest##*.} + 1))"
fi
