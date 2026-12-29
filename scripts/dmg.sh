#!/bin/zsh
# Puts a signed Domo into a disk image, next to a link to Applications.
#
#   scripts/dmg.sh path/to/Domo.app folder
#
# Prints the image's path: folder/Domo-2.5-arm64.dmg, or -x86_64 for Intel.
set -euo pipefail
app=${1:?Which app?} folder=${2:?Which folder?}
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
image=$folder/Domo-$version-$(lipo -archs "$app/Contents/MacOS/Domo").dmg
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto "$app" "$work/Domo/Domo.app"
ln -s /Applications "$work/Domo/Applications"
mkdir -p "$folder"
hdiutil create -quiet -ov -volname Domo -srcfolder "$work/Domo" -fs HFS+ -format ULMO "$image"
echo "$image"
