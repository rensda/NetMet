#!/bin/bash
# Builds what windows/test.ps1 needs to try an update: version 1.0.0, which looks for updates on this computer,
# and a site that offers 1.0.1, once signed correctly and once with a wrong key. Uses throwaway keys.
# Also builds a package that keeps Windows Installer busy.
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

# An installation that takes two minutes, or fails without a trace as soon as someone ends its "ping".
cat > "$work/busy.wxs" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Wix xmlns="http://schemas.microsoft.com/wix/2006/wi">
  <Product Id="*" Name="Busy" Manufacturer="NetMet" Version="1.0.0" Language="1033" UpgradeCode="0D7F6A3B-52C1-4E0E-8B57-9C1E2A4D6F80">
    <Package InstallerVersion="500" Compressed="yes" InstallScope="perUser" />
    <Property Id="PING" Value="C:\Windows\System32\PING.EXE" />
    <Directory Id="TARGETDIR" Name="SourceDir">
      <Component Id="Nothing" Guid="5B0E3F0C-7A6D-4B0B-9F43-1D2C3B4A5E6F">
        <RegistryValue Root="HKCU" Key="Software\NetMetBusy" Name="Installed" Type="integer" Value="1" KeyPath="yes" />
      </Component>
    </Directory>
    <Feature Id="Main" Level="1">
      <ComponentRef Id="Nothing" />
    </Feature>
  </Product>
</Wix>
XML
wixl -o "$out/busy.msi" "$work/busy.wxs"
# 50: run the program that a property names, wait, fail if it fails.
msibuild "$out/busy.msi" -q "INSERT INTO \`CustomAction\` (\`Action\`, \`Type\`, \`Source\`, \`Target\`) VALUES ('Wait', 50, 'PING', '-n 120 127.0.0.1')"
msibuild "$out/busy.msi" -q "INSERT INTO \`InstallExecuteSequence\` (\`Action\`, \`Sequence\`) VALUES ('Wait', 1450)"
