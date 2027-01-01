#!/bin/bash
# Builds the installer dist/windows/NetMet.msi. Runs on Ubuntu and needs Rust, the .NET SDK
# (8 or newer) and the packages gcc-mingw-w64-x86-64, wixl and msitools.
# Usage: windows/package.sh <version>
# NETMET_UPDATE_KEY replaces the public key that updates are checked against. If it is empty, the app has no update function.
set -euo pipefail
cd "$(dirname "$0")"

version=$1
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
target=x86_64-pc-windows-gnu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() { # <url> <sha256> <file>
    curl -sSfL --retry 3 -o "$work/$3" "https://github.com/$1"
    echo "$2  $work/$3" | sha256sum --check --quiet
}
fetch vslavik/winsparkle/releases/download/v0.9.4/WinSparkle-0.9.4.zip \
    6037df37fc263bd1650a1c4949681a9d40ffe991d01f35892a406cb5d103c976 winsparkle.zip
# The driver that reads the temperature of CPU, mainboard and memory. A newer version also needs a new sensors/version.txt.
driver=1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032
fetch namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe "$driver" PawnIO_setup.exe
unzip -q "$work/winsparkle.zip" 'WinSparkle-0.9.4/*' -d "$work"

# An installed sensor service is only replaced by one with a higher version, so a change must not go unnoticed.
contents=$(cd sensors && cat ./*.cs ./*.csproj ./*.c ./*.rc ./*.manifest packages.lock.json version.txt - <<< "$driver" | sha256sum | cut -d ' ' -f 1)
if [ "$contents" != "$(cat sensors/contents.sha256)" ]; then
    echo "The sensor service has changed. If a release contains its present version, raise sensors/version.txt. Then put this into sensors/contents.sha256: $contents" >&2
    exit 1
fi

NETMET_UPDATE_KEY=${NETMET_UPDATE_KEY-$(cat update-key.txt)}
[ -n "$NETMET_UPDATE_KEY" ] || unset NETMET_UPDATE_KEY
export NETMET_VERSION=$version ${NETMET_UPDATE_KEY+NETMET_UPDATE_KEY}
if command -v rustup > /dev/null; then rustup target add "$target"; fi
cargo build --release --locked --target "$target" --target-dir ../dist/windows-build

build=$work/files
mkdir "$build"
x86_64-w64-mingw32-windres -I sensors sensors/uninstall.rc "$work/uninstall.o"
x86_64-w64-mingw32-gcc -municode -mwindows -static -Os -s -Wall -Wextra -Werror -o "$work/uninstall.exe" sensors/uninstall.c "$work/uninstall.o" -lshlwapi -luserenv
DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 dotnet build sensors/NetMetSensors.csproj -c Release --verbosity quiet \
    -p:RestoreLockedMode=true -p:PawnIO="$driver" -p:Uninstaller="$work/uninstall.exe" -o "$work/sensors"
cp "$work/sensors/NetMetSensors.exe" "$work/PawnIO_setup.exe" "$build/"
cp "../dist/windows-build/$target/release/NetMet.exe" "$work/WinSparkle-0.9.4/x64/Release/WinSparkle.dll" "$build/"
# Notepad shows them, so give them Windows line endings.
sed 's/$/\r/' ../LICENSE > "$build/LICENSE.txt"
{
    cat licenses/third-party.txt "$work/WinSparkle-0.9.4/COPYING"
    printf '\n\nexpat, which is part of WinSparkle:\n\n'
    cat "$work/WinSparkle-0.9.4/COPYING.expat"
} | tr -d '\r' | sed 's/$/\r/' > "$build/LICENSES-third-party.txt"
x86_64-w64-mingw32-gcc -municode -mwindows -static -Os -s -Wall -Wextra -Werror -o "$build/helper.exe" installer/helper.c -lshlwapi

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
expect CustomAction "$(printf 'Cleanup\t66\tHelper\tcleanup [UILevel]\t')"
expect CustomAction "$(printf 'StartNetMet\t210\tNetMet.exe\t\t')"
# 10: compressed and no admin rights needed.
msiinfo suminfo "$msi" | grep -q '^Source: 10 '
echo "Built dist/windows/NetMet.msi"
