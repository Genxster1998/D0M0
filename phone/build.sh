#!/bin/bash
# Makes the program that Domo runs on the phone, app-icons.dat, from the Java
# files here. GitHub Actions runs this (.github/workflows/phone.yml), with
# fixed versions of the tools, so that the same source gives the same file.
#
#   phone/build.sh <file to write>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
android=$ANDROID_HOME/platforms/android-35/android.jar
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/classes"
javac --release 8 -Xlint:-options -encoding UTF-8 -classpath "$android" -d "$work/classes" "$here"/*.java
"$ANDROID_HOME/build-tools/35.0.0/d8" --release --min-api 21 --lib "$android" --output "$work/app-icons.jar" "$work"/classes/domo/*.class
# A jar by another name, as Xcode leaves files called .jar out of apps.
cp "$work/app-icons.jar" "$1"
