#!/bin/zsh
# Signs an app that scripts/build.sh made.
#
#   scripts/sign.sh path/to/Domo.app
#
# With a certificate, macOS takes each version for the same app, and
# permissions like Accessibility stay: the one from make-certificate.sh, or an
# "Apple Development" one. Without any, or with DOMO_SIGN_AS=-, the signature
# belongs to nobody.
set -euo pipefail
app=${1:?Which app?}
# One made on this Mac counts as untrusted, which doesn't matter for signing.
known=$(security find-identity -p codesigning)
find() { sed -nE "/\"$1/{s/^ *[0-9]+\\) ([0-9A-F]{40}) .*/\\1/p;q;}" <<< "$known"; }
identity=${DOMO_SIGN_AS:-$(find "Domo Release\"")}
identity=${identity:-$(find "Apple Development: ")}
identity=${identity:--}
[[ $identity == - ]] && echo "Signing without a certificate" || echo "Signing with a certificate"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
allow() {
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' > "$work/$1"
  printf '<key>com.apple.security.%s</key><true/>' "${@:2}" >> "$work/$1"
  printf '</dict></plist>' >> "$work/$1"
}
allow share app-sandbox files.user-selected.read-only
# Without this, macOS doesn't even ask whether Domo may know network names.
allow domo personal-information.location
# Libraries of others need a certificate from Apple, or this. Only the updater
# has one: Sparkle.
allow update cs.disable-library-validation
sign() { codesign --force --options runtime --timestamp=none --sign "$identity" "$@"; }

# The hardened runtime keeps other programs from putting code into Domo.
# From the inside out: each signature covers what's in it.
sign "$app/Contents/Frameworks/MediaRemoteAdapter.framework"
sign --identifier com.genx.domo.Dock "$app/Contents/Helpers/DomoDock"
if [[ -d $app/Contents/PlugIns/DomoShare.appex ]]; then
  update=$app/Contents/Helpers/DomoUpdate.app
  sparkle=$update/Contents/Frameworks/Sparkle.framework
  sign "$sparkle/Versions/B/Autoupdate"
  sign "$sparkle/Versions/B/Updater.app"
  sign "$sparkle"
  sign --entitlements "$work/update" "$update"
  sign "$app/Contents/XPCServices/DomoKey.xpc"
  sign --entitlements "$work/share" "$app/Contents/PlugIns/DomoShare.appex"
fi
sign --entitlements "$work/domo" "$app"
codesign --verify --deep --strict "$app"
