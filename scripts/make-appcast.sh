#!/bin/bash
# Writes appcast.xml, the file OpenAux reads to find a new version, to standard output.
# Usage: scripts/make-appcast.sh <version> <zip> <zip's URL> <release page URL> [sign_update options]
# Signs the zip with the update key in the login keychain. Installed copies only accept updates signed with that key.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$1" ZIP="$2" URL="$3" PAGE="$4"; shift 4
swift package --disable-keychain resolve >&2 # gets Sparkle's tools
SIGNATURE="$(.build/artifacts/sparkle/Sparkle/bin/sign_update "$@" "$ZIP")" # sparkle:edSignature="…" length="…"
[[ "$SIGNATURE" == *edSignature=*length=* ]] || { echo "could not sign $ZIP" >&2; exit 1; }
cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$(plutil -extract CFBundleName raw Resources/Info.plist)</title>
    <item>
      <title>$VERSION</title>
      <link>$PAGE</link>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)</sparkle:minimumSystemVersion>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
