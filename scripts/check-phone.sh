#!/bin/zsh
# Runs the app's own code against the phone adb is connected to, and says what
# works: an app in a window, the screen, the sound, files, calls, contacts, and
# KDE Connect through adb. It calls nobody, and tells of contacts and messages
# only how many there are. It also reads a page of its own, without the camera.
# Nothing shows on the Mac, and a Domo that's running isn't disturbed. On the
# phone, an app opens on a display nobody sees. A phone that is asleep is woken
# with its screen dark, and sleeps again afterwards. Only then, or with
# -DomoCheckInterrupts YES, the connection is interrupted too, which puts the
# app on the phone's own screen for a moment.
#
#   scripts/check-phone.sh [-DomoCheckParts pages,app,icons,screen,sound,files,calls,search,kde]
#                          [-DomoCheckPhone com.android.deskclock]
#                          [-DomoCheckDevice <the phone's KDE Connect id>]
#                          [-DomoCheckAddress 192.168.1.20:5555]
#                          [-DomoCheckInterrupts YES]
#
# With an address, it goes there with an adb server of its own, which ends
# afterwards.
#
# Without adb, through Shizuku: DOMO_THEN=path/to/check-phone.sh domo/phone.py
# on the branch of Domo for Android pairs a pretend computer and runs this.
#
# DOMO_CHECK_APP=path/to/Domo.app says which app: one from `scripts/build.sh
# check`, signed with scripts/sign.sh.
set -euo pipefail
cd "${0:A:h:h}"
work=$(mktemp -d)
settings=com.genx.domo.check
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanUp() {
  # macOS would go on taking it for one of the apps that open domo: links.
  $register -u "$work/app/Domo Check.app" >/dev/null 2>&1 || true
  rm -rf "$work/app" "$work/home"
  defaults delete $settings >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$settings.plist"
}
trap cleanUp EXIT

mkdir -p "$work/app"
ditto "${DOMO_CHECK_APP:?Which app?}" "$work/app/Domo Check.app"

# A home folder of its own, so that it makes an identity of its own too.
mkdir -p "$work/home/Library/Application Support/Domo" "$work/pictures"
through=()
if [[ -n ${DOMO_CHECK_IDENTITY:-} ]]; then
  # The computer that domo/phone.py of Domo for Android has just paired.
  own="$work/home/Library/Application Support/Domo"
  cp "$DOMO_CHECK_IDENTITY/computer.pem" "$own/certificate.pem"
  cp "$DOMO_CHECK_IDENTITY/computer-key.pem" "$own/key.pem"
  printf check > "$own/identity.pass"
  /usr/bin/openssl pkcs12 -export -in "$own/certificate.pem" -inkey "$own/key.pem" -out "$own/identity.p12" -passout pass:check
  through=(-domo_device_id "$DOMO_CHECK_ID" -DomoCheckShizuku "$DOMO_CHECK_SHIZUKU")
fi
echo "Pictures of the app's window go to $work/pictures"
cd "$work"
# The app is built for tests, and would leave a file about their coverage.
LLVM_PROFILE_FILE=/dev/null CFFIXED_USER_HOME="$work/home" "$work/app/Domo Check.app/Contents/MacOS/Domo" \
  -DomoCheckPhone com.android.deskclock -DomoCheckFolder "$work/pictures" -domo_device_name "Domo Check" $through "$@"
