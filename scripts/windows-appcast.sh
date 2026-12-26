#!/bin/bash
# Prints the update feed for Windows, which WinSparkle reads. "/passive" installs without questions and shows the progress.
# NetMet itself now ignores sparkle:installerArguments, which the signature does not cover (windows/src/update.rs).
# They have to stay in the feed, because older installed versions update with them.
# Usage: scripts/windows-appcast.sh <version> <download-url> <msi> <base64 Ed25519 signature of the msi>
set -euo pipefail

[ "$(base64 -d <<< "$4" | wc -c | tr -d ' ')" = 64 ]
cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>NetMet</title>
    <item>
      <title>NetMet $1</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$1</sparkle:version>
      <sparkle:shortVersionString>$1</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>10.0.22000</sparkle:minimumSystemVersion>
      <enclosure url="$2" length="$(wc -c < "$3" | tr -d ' ')" type="application/octet-stream" sparkle:os="windows-x64" sparkle:installerArguments="/passive /norestart" sparkle:edSignature="$4" />
    </item>
  </channel>
</rss>
XML
