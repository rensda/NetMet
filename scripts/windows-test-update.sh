#!/bin/bash
# Builds what windows/test.ps1 needs to try an update: version 1.0.0, which looks for updates on this computer,
# and a site that offers 1.0.1, once signed correctly and once with a wrong key. Uses throwaway keys.
# Writes dist/windows-test. Runs on Ubuntu, like windows/package.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

url=http://127.0.0.1:8123/
out=dist/windows-test
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"
mkdir -p "$out/site"

openssl genpkey -algorithm ed25519 -out "$work/right.pem"
openssl genpkey -algorithm ed25519 -out "$work/wrong.pem"
NETMET_UPDATE_KEY=$(openssl pkey -in "$work/right.pem" -pubout -outform DER | tail -c 32 | base64)
export NETMET_UPDATE_KEY NETMET_FEED_URL=${url}appcast-windows.xml

windows/package.sh 1.0.0
mv dist/windows/NetMet.msi "$out/NetMet-1.0.0.msi"
windows/package.sh 1.0.1
mv dist/windows/NetMet.msi "$out/site/NetMet.msi"
for key in right wrong; do
    signature=$(openssl pkeyutl -sign -rawin -inkey "$work/$key.pem" -in "$out/site/NetMet.msi" | base64 -w0)
    # The signature does not cover the feed, so NetMet has to ignore its arguments. With this one the installer would fail.
    scripts/windows-appcast.sh 1.0.1 "${url}NetMet.msi" "$out/site/NetMet.msi" "$signature" |
        sed 's|installerArguments="|&TRANSFORMS=missing.mst |' > "$out/$key.xml"
    grep -q TRANSFORMS "$out/$key.xml"
done
