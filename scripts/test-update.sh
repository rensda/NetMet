#!/bin/bash
# Installs version 1.0.0, serves 1.0.1 locally and checks that the app updates itself,
# but not from a feed that was changed after signing.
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
feed=dist/release/appcast.xml
cp "$feed" "$work/appcast.xml"
sed 's/<title>NetMet</<title>NotMet</' "$work/appcast.xml" > "$feed"
if cmp -s "$feed" "$work/appcast.xml"; then
    echo "The feed was not changed."
    exit 1
fi
python3 -m http.server 8123 --bind localhost --directory dist/release > "$work/server.log" 2>&1 &
server=$!
finish() {
    kill $server
    cat "$work/server.log"
    defaults read io.github.rensda.netmet || true
    log show --last 5m --style compact --predicate '(process == "NetMet" OR process == "Autoupdate" OR process == "Updater") AND NOT subsystem BEGINSWITH "com.apple.FrontBoard" AND NOT subsystem BEGINSWITH "com.apple.AppKit"' \
        | grep -F org.sparkle-project | head -40 || true
}
trap finish EXIT

quit() {
    osascript -e 'tell application id "io.github.rensda.netmet" to quit' || pkill -TERM -x NetMet
}

# NetMet checks for updates as soon as it starts, so the server must be up first.
curl -sf --retry 30 --retry-delay 1 --retry-connrefused -o /dev/null "${url}appcast.xml"
# As if Sparkle had refused the signature of the feed for years. It would then accept a changed one, but Info.plist forbids that.
refusal=SUInitialFailedFeedSigningValidationDate
defaults write io.github.rensda.netmet "$refusal" -date '2020-01-01 00:00:00 +0000'
open "$work/NetMet.app"
feeds() { grep -c 'GET /appcast.xml' "$work/server.log" || true; }
for _ in $(seq 60); do
    [ "$(feeds)" -gt 1 ] && break # The first one was curl.
    sleep 1
done
[ "$(feeds)" -gt 1 ] # Fails if NetMet did not look for an update.
sleep 10 # Time for a download that must not happen.
if grep -q 'GET /NetMet.zip' "$work/server.log"; then
    echo "NetMet accepted a feed that was changed after signing."
    exit 1
fi
quit
for _ in $(seq 30); do
    pgrep -x NetMet > /dev/null || break
    sleep 1
done

cp "$work/appcast.xml" "$feed"
defaults delete io.github.rensda.netmet "$refusal" 2>/dev/null || true
# Otherwise the next check is a day away.
defaults delete io.github.rensda.netmet SULastCheckTime 2>/dev/null || true
open "$work/NetMet.app"
for _ in $(seq 60); do
    grep -q 'GET /NetMet.zip' "$work/server.log" && break
    sleep 1
done
sleep 10 # Sparkle unpacks and verifies the download, then installs it on quit.
quit
for _ in $(seq 30); do
    version=$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null || true)
    [ "$version" = 1.0.1 ] && break
    sleep 1
done
echo "Installed version: $version"
[ "$version" = 1.0.1 ]
codesign --verify --strict "$work/NetMet.app"
