#!/bin/zsh
# Makes the draft that release.yml left public. From then on, every Domo finds
# the new version.
#
#   scripts/publish.sh 2.5 [path/to/Domo-for-Android-1.6.2.apk]
#
# Without an Android app, it takes the one from the last release along.
#
# Needs the GitHub CLI, signed in, and in the login keychain the certificate
# and the key for updates.
set -euo pipefail
version=${1:?Which version?}
phone=${2:+${2:A}}
cd "${0:A:h:h}"
repository=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh release download "v$version" --repo "$repository" --pattern "Domo-$version-*.dmg" --dir "$work"
certificate=$(security find-certificate -c "Domo Release" -Z | sed -n 's/^SHA-1 hash: //p' | head -1)
for arch in arm64 x86_64; do
  hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/image" "$work/Domo-$version-$arch.dmg"
  codesign --verify --deep --strict -R="identifier \"com.genx.domo\" and certificate leaf = H\"$certificate\"" "$work/image/Domo.app" && fine=true || fine=false
  hdiutil detach -quiet "$work/image"
  $fine
done

if [[ -z ${SPARKLE_BIN:-} ]]; then
  gh release download 2.11.1 --repo sparkle-project/Sparkle --pattern Sparkle-2.11.1.tar.xz --dir "$work"
  shasum -a 256 -c - <<< "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $work/Sparkle-2.11.1.tar.xz" >/dev/null
  mkdir "$work/sparkle"
  tar -xJf "$work/Sparkle-2.11.1.tar.xz" -C "$work/sparkle"
  export SPARKLE_BIN=$work/sparkle/bin
fi
for arch in arm64 x86_64; do
  image=Domo-$version-$arch.dmg
  scripts/feed.sh "$work/$image" "https://github.com/$repository/releases/download/v$version/$image" "docs/releases/$version.md" > "$work/appcast-$arch.xml"
done
if [[ -z $phone ]]; then
  gh release download --repo "$repository" --pattern "Domo-for-Android-*.apk" --dir "$work"
  phone=("$work"/Domo-for-Android-*.apk)
fi
gh release upload "v$version" "$work"/appcast-*.xml $phone --repo "$repository"
gh release edit "v$version" --repo "$repository" --draft=false --latest
