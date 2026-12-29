#!/bin/zsh
# Runs unit tests that scripts/build-tests.sh compiled, without Xcode.
#
#   scripts/run-tests.sh path/to/Domo.app [name of a suite or test]...
#
# Leaves out what opens windows, puts icons into the Dock, uses the clipboard
# or needs a phone: that would be in the way on a Mac in use. GitHub runs all.
# The tests have a home folder and an id of their own.
set -euo pipefail
here=${0:A:h}
source=${1:?Which app?}
shift
source=${source:A}
work=$(mktemp -d)
settings=com.genx.domo.check
cleanUp() {
  rm -rf "$work"
  defaults delete $settings >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$settings.plist"
}
trap cleanUp EXIT
app="$work/Domo Tests.app"
ditto "$source" "$app"
codesign --force --sign - "$app/Contents/Frameworks/libDomo.dylib" 2>/dev/null
codesign --force --sign - "$app/Contents/MacOS/DomoTests" 2>/dev/null
"$here/sign.sh" "$app" 2>/dev/null
mkdir -p "$work/home/Library/Application Support"
skip=(UISnapshots MarketingCaptures PresenceTests DockIconTests DockAppTests ReachTests ScanCameraTests ScanModelTests
  ScanWindowTests MirrorSessionTests LagTests HoverLabelTests PanelSearchTests ClipboardImageTests IntentTests
  ADBKeyTests SFTPLiveTests PhoneSleepTests SyncRecoveryTests NowPlayingReaderTests RecorderTests)
arguments=()
for name in $skip; do arguments+=(--skip "\\.$name/"); done
for name in "$@"; do arguments+=(--filter "$name"); done
CFFIXED_USER_HOME="$work/home" "$app/Contents/MacOS/DomoTests" --no-parallel $arguments
