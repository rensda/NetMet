#!/bin/bash
# Installs version 1.0.0, serves 1.0.1 locally and checks that the app updates itself.
# Uses a throwaway key. Meant for CI: it starts and quits NetMet.
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_PRIVATE_KEY=$(openssl rand -base64 32)
export SPARKLE_PRIVATE_KEY
work=$(mktemp -d)
url=http://localhost:8123/

scripts/package.sh 1.0.0 "$url"
mv dist/NetMet.app "$work/NetMet.app"
plist="$work/NetMet.app/Contents/Info.plist"
plutil -replace SUFeedURL -string "${url}appcast.xml" "$plist"
plutil -replace SUAutomaticallyUpdate -bool true "$plist"
plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
codesign --force --sign - "$work/NetMet.app"

scripts/package.sh 1.0.1 "$url"
python3 -m http.server 8123 --bind localhost --directory dist/release > "$work/server.log" 2>&1 &
server=$!
finish() {
    kill $server
    cat "$work/server.log"
    defaults read io.github.rensda.netmet || true
    log show --last 3m --style compact --predicate '(process == "NetMet" OR process == "Autoupdate" OR process == "Updater") AND NOT subsystem BEGINSWITH "com.apple.FrontBoard" AND NOT subsystem BEGINSWITH "com.apple.AppKit"' \
        | grep -F org.sparkle-project | head -40 || true
}
trap finish EXIT

# NetMet checks for updates as soon as it starts, so the server must be up first.
curl -sf --retry 30 --retry-delay 1 --retry-connrefused -o /dev/null "${url}appcast.xml"
open "$work/NetMet.app"
for _ in $(seq 60); do
    grep -q 'GET /NetMet.zip' "$work/server.log" && break
    sleep 1
done
sleep 10 # Sparkle unpacks and verifies the download, then installs it on quit.
osascript -e 'tell application id "io.github.rensda.netmet" to quit' || pkill -TERM -x NetMet
for _ in $(seq 30); do
    version=$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null || true)
    [ "$version" = 1.0.1 ] && break
    sleep 1
done
echo "Installed version: $version"
[ "$version" = 1.0.1 ]
codesign --verify --strict "$work/NetMet.app"
