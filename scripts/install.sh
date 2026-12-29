#!/bin/zsh
# Installs an app that scripts/build.sh made and scripts/sign.sh signed.
#
#   scripts/install.sh path/to/Domo.app [folder]     /Applications without one
#
# A Domo that's already there goes to the Trash. Pairings and settings live
# elsewhere and stay.
set -euo pipefail
new=${1:?Which app?}
folder=${2:-/Applications}
app=${folder:A}/Domo.app
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto "$new" "$work/Domo.app"
codesign --verify --deep --strict "$work/Domo.app"

running() { pgrep -f "^$app/Contents/MacOS/Domo\$"; }
isRunning() { running >/dev/null; }
wasRunning=false
if isRunning; then
  wasRunning=true
  echo "Quitting Domo"
  running | xargs kill -TERM
  # With phone windows open it takes a while.
  for _ in {1..200}; do isRunning || break; sleep 0.2; done
  if isRunning; then
    echo "Domo is still running. Quit it, then run this again." >&2
    exit 1
  fi
fi

[[ ! -e $app ]] || /usr/bin/trash --stopOnError "$app"
ditto "$work/Domo.app" "$app"
echo "Installed it in ${folder:A}"
if $wasRunning; then open "$app"; fi
