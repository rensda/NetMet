#!/bin/bash
# Builds the installer dist/windows/NetMet.msi. Runs on Ubuntu and needs Rust and the packages gcc-mingw-w64-x86-64, wixl and msitools.
# Usage: windows/package.sh <version>
# NETMET_UPDATE_KEY replaces the public key that updates are checked against. If it is empty, the app has no update function.
set -euo pipefail
cd "$(dirname "$0")"

version=$1
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
target=x86_64-pc-windows-gnu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl -sSfL --retry 3 -o "$work/winsparkle.zip" https://github.com/vslavik/winsparkle/releases/download/v0.9.4/WinSparkle-0.9.4.zip
echo "6037df37fc263bd1650a1c4949681a9d40ffe991d01f35892a406cb5d103c976  $work/winsparkle.zip" | sha256sum --check --quiet
unzip -q "$work/winsparkle.zip" 'WinSparkle-0.9.4/*' -d "$work"

NETMET_UPDATE_KEY=${NETMET_UPDATE_KEY-$(cat update-key.txt)}
[ -n "$NETMET_UPDATE_KEY" ] || unset NETMET_UPDATE_KEY
export NETMET_VERSION=$version ${NETMET_UPDATE_KEY+NETMET_UPDATE_KEY}
if command -v rustup > /dev/null; then rustup target add "$target"; fi
cargo build --release --locked --target "$target" --target-dir ../dist/windows-build

build=$work/files
mkdir "$build"
cp "../dist/windows-build/$target/release/NetMet.exe" "$work/WinSparkle-0.9.4/x64/Release/WinSparkle.dll" "$build/"
# Notepad shows them, so give them Windows line endings.
sed 's/$/\r/' ../LICENSE > "$build/LICENSE.txt"
cat licenses/third-party.txt "$work/WinSparkle-0.9.4/COPYING" | tr -d '\r' | sed 's/$/\r/' > "$build/LICENSES-third-party.txt"
x86_64-w64-mingw32-gcc -municode -mwindows -static -Os -s -Wall -Wextra -Werror -o "$build/helper.exe" installer/helper.c

mkdir -p ../dist/windows
msi=../dist/windows/NetMet.msi
rm -f "$msi"
wixl -a x64 -D Version="$version" -D Build="$build" -D Windows=. -o "$msi" installer/NetMet.wxs
grep -v '^--' installer/NetMet.sql | while IFS= read -r statement; do
    msibuild "$msi" -q "$statement"
done

# wixl only warns about what it does not understand, so look at the result.
expect() { # <table> <line>
    msiinfo export "$msi" "$1" | tr -d '\r' | grep -qxF "$2" || { echo "NetMet.msi: $1 lacks: $2" >&2; exit 1; }
}
expect Property "$(printf 'ProductVersion\t%s' "$version")"
expect LaunchCondition "$(printf 'Installed OR CURRENTBUILD >= 22000\tNetMet braucht Windows 11.')"
expect InstallExecuteSequence "$(printf 'RemoveExistingProducts\t\t1501')"
expect CustomAction "$(printf 'StopNetMet\t66\tHelper\tstop\t')"
expect CustomAction "$(printf 'Cleanup\t66\tHelper\tcleanup\t')"
expect CustomAction "$(printf 'StartNetMet\t210\tNetMet.exe\t\t')"
# 10: compressed and no admin rights needed.
msiinfo suminfo "$msi" | grep -q '^Source: 10 '
echo "Built dist/windows/NetMet.msi"
