#!/bin/zsh
# Writes the feed that Domo finds a new version with, signed with the key for
# updates. The key is in the login keychain of whoever publishes Domo; its other
# half is in Domo/Info.plist.
#
#   scripts/feed.sh path/to/Domo-2.5-arm64.dmg its-address notes.md > appcast-arm64.xml
#
# Apple silicon and Intel have a feed each.
#
# SPARKLE_BIN is the folder "bin" of Sparkle's release.
set -euo pipefail
image=${1:?Which image?} address=${2:?Where will it be?} notes=${3:?Which notes?}
work=$(mktemp -d)
trap 'hdiutil detach -quiet "$work/image" || true; rm -rf "$work"' EXIT
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/image" "$image"
app=$work/image/Domo.app
read() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
needs=
[[ $(lipo -archs "$app/Contents/MacOS/Domo") != arm64 ]] || needs='<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>'
signature=$("$SPARKLE_BIN/sign_update" --account domo "$image")
cat > "$work/appcast.xml" <<END
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Domo</title>
    <item>
      <title>$(read CFBundleShortVersionString)</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$(read CFBundleVersion)</sparkle:version>
      <sparkle:shortVersionString>$(read CFBundleShortVersionString)</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(read LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      $needs
      <description sparkle:format="markdown"><![CDATA[$(<"$notes")]]></description>
      <enclosure url="$address" type="application/octet-stream" $signature />
    </item>
  </channel>
</rss>
END
"$SPARKLE_BIN/sign_update" --account domo "$work/appcast.xml" >&2
cat "$work/appcast.xml"
