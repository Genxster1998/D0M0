#!/usr/bin/env bash
# Builds Domo, on a Mac with Xcode or on Linux.
#
#   scripts/build.sh [release|check|key] [arm64|x86_64]
#
# "check" makes the debug copy that scripts/check-phone.sh and the tests take,
# with an id of its own. "key" compiles Vendor/DomoKey again. Linux needs swift,
# ld64.lld, llvm-strip, python3, zip, and Apple's SDK as xtool installs it
# (`xtool sdk install`).
#
# The app isn't signed yet: scripts/sign.sh does that on a Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
kind=${1:-release}
arch=${2:-arm64}
target=15.0
if [[ $(uname) == Darwin ]]; then
  sdk=$(xcrun --sdk macosx --show-sdk-path)
  sdk_version=$(xcrun --sdk macosx --show-sdk-version)
  toolchain=()
  linking=()
  strip=(xcrun strip -x)
  cores=$(sysctl -n hw.ncpu)
else
  bundle=${DARWIN_SWIFT_SDK:-$HOME/.swiftpm/swift-sdks/darwin.artifactbundle}/Developer
  sdk=${MACOS_SDK:-$(ls -d "$bundle"/Platforms/MacOSX.platform/Developer/SDKs/MacOSX[0-9]*.*.sdk | sort -V | tail -1)}
  sdk_version=$(basename "$sdk" .sdk); sdk_version=${sdk_version#MacOSX}
  toolchain=(-resource-dir "$bundle/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
    -plugin-path "${SWIFT_PLUGINS:-/usr/lib/swift/usr/lib/swift/host/plugins}")
  # Xcode adds the last one by itself: it finds out which macOS it runs on.
  linking=("-use-ld=${LLD_BIN:-$(command -v ld64.lld)}" -Xlinker -arch -Xlinker "$arch"
    -Xlinker -platform_version -Xlinker macos -Xlinker "$target" -Xlinker "$sdk_version"
    -Xlinker "$(ls "$bundle"/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/*/lib/darwin/libclang_rt.osx.a | tail -1)")
  strip=(llvm-strip -x)
  cores=$(nproc)
fi
out=build/$kind-$arch
app=$out/Domo.app

rm -rf "$out"
mkdir -p "$out/tmp" "$app"/Contents/{MacOS,Resources,Helpers,Frameworks,PlugIns}

swift=(swiftc -target "$arch-apple-macosx$target" -sdk "$sdk" ${toolchain[@]+"${toolchain[@]}"}
  -Xfrontend -enable-cross-import-overlays -swift-version 5 -suppress-warnings -j "$cores"
  -enable-upcoming-feature DisableOutwardActorInference -enable-upcoming-feature GlobalActorIsolatedTypesUsability
  -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature InferSendableFromCaptures
  -enable-upcoming-feature NonisolatedNonsendingByDefault ${linking[@]+"${linking[@]}"})
if [[ $kind == check ]]; then swift+=(-Onone -D DEBUG); else swift+=(-O -whole-module-optimization); fi

if [[ $kind == key ]]; then
  "${swift[@]}" -module-name DomoKey -o "$out/DomoKey" DomoKey/main.swift Domo/Security/{KeyKeeping,MacSeal}.swift
  "${strip[@]}" "$out/DomoKey"
  mv "$out/DomoKey" "Vendor/DomoKey/DomoKey-$arch"
  rm -rf "$out"
  exit
fi

sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Domo -name '*.swift' | sort)
echo "Domo: ${#sources[@]} files"
"${swift[@]}" -parse-as-library -module-name Domo -default-isolation MainActor -enable-upcoming-feature MemberImportVisibility \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/Contents/MacOS/Domo" "${sources[@]}"
echo "DomoDock"
"${swift[@]}" -module-name DomoDock -o "$app/Contents/Helpers/DomoDock" DomoDock/*.swift
if [[ $kind != check ]]; then
  echo "DomoShare"
  share=$app/Contents/PlugIns/DomoShare.appex/Contents
  mkdir -p "$share"/{MacOS,Resources}
  # An extension starts in the system's code, not in a main function.
  "${swift[@]}" -parse-as-library -application-extension -module-name DomoShare -enable-upcoming-feature MemberImportVisibility \
    -Xlinker -e -Xlinker _NSExtensionMain -framework Foundation \
    -Xlinker -rpath -Xlinker @executable_path/../../../../Frameworks -o "$share/MacOS/DomoShare" DomoShare/*.swift
  cp DomoShare/icon.icns "$share/Resources/"
  echo "DomoUpdate"
  update=$app/Contents/Helpers/DomoUpdate.app/Contents
  mkdir -p "$update"/{MacOS,Frameworks,Resources}
  "${swift[@]}" -module-name DomoUpdate -default-isolation MainActor -F Vendor/Sparkle -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$update/MacOS/DomoUpdate" DomoUpdate/main.swift
  cp -a Vendor/Sparkle/Sparkle.framework "$update/Frameworks/"
  rm -rf "$update"/Frameworks/Sparkle.framework/{Headers,Modules} "$update"/Frameworks/Sparkle.framework/Versions/B/{Headers,Modules}
  cp Vendor/FromXcode/AppIcon.icns "$update/Resources/"
fi
if [[ $kind != check ]]; then
  "${strip[@]}" "$app/Contents/MacOS/Domo" "$app/Contents/Helpers/DomoDock" "$share/MacOS/DomoShare" "$update/MacOS/DomoUpdate"
  # As it is: other code couldn't read the key that this one saved.
  key=$app/Contents/XPCServices/DomoKey.xpc/Contents
  mkdir -p "$key/MacOS"
  cp "Vendor/DomoKey/DomoKey-$arch" "$key/MacOS/DomoKey"
  cp DomoKey/Info.plist "$key/"
fi

cp Domo/Resources/* "$app/Contents/Resources/"
cp -R Vendor/FromXcode/{Assets.car,AppIcon.icns,Metadata.appintents} "$app/Contents/Resources/"
cp -a Vendor/MediaRemoteAdapter/MediaRemoteAdapter.framework "$app/Contents/Frameworks/"
printf 'APPL????' > "$app/Contents/PkgInfo"

python3 - "$app" "$kind" "$target" "$sdk_version" "$arch" <<'END'
import pathlib, plistlib, re, sys

app, kind, target, sdk, arch = pathlib.Path(sys.argv[1]), *sys.argv[2:]
project = pathlib.Path("Domo.xcodeproj/project.pbxproj").read_text()


def settings(bundle):
    """Of the Release configuration of the target with this id."""
    blocks = re.findall(r"isa = XCBuildConfiguration;\s*buildSettings = \{(.*?)\n\t\t\t\};\s*name = Release;", project, re.S)
    block = next(block for block in blocks if f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};" in block)
    return {key: value.strip('"') for key, value in re.findall(r'^\t+([A-Z][A-Za-z_]+) = (.*);$', block, re.M)}


def write(source, place, bundle, name, package, like=None, **more):
    of = settings(like or bundle)
    info = plistlib.loads(pathlib.Path(source).read_bytes())
    info |= {
        "CFBundleDevelopmentRegion": "en", "CFBundleExecutable": name, "CFBundleIdentifier": bundle, "CFBundleName": name,
        "CFBundleInfoDictionaryVersion": "6.0", "CFBundlePackageType": package, "CFBundleSupportedPlatforms": ["MacOSX"],
        "CFBundleShortVersionString": of["MARKETING_VERSION"], "CFBundleVersion": of["CURRENT_PROJECT_VERSION"],
        "LSMinimumSystemVersion": target, "DTPlatformName": "macosx", "DTPlatformVersion": sdk, "DTSDKName": f"macosx{sdk}",
        "NSHumanReadableCopyright": of["INFOPLIST_KEY_NSHumanReadableCopyright"],
    } | more
    place.write_bytes(plistlib.dumps(info))
    return of


of = settings("com.genx.domo")
write("Domo/Info.plist", app / "Contents/Info.plist", "com.genx.domo", "Domo", "APPL", LSUIElement=True, NSAccentColorName="AccentColor",
      CFBundleIconFile="AppIcon", CFBundleIconName="AppIcon", LSArchitecturePriority=[arch],
      SUFeedURL=f"https://github.com/Genxster1998/D0M0/releases/latest/download/appcast-{arch}.xml",
      NSLocalNetworkUsageDescription=of["INFOPLIST_KEY_NSLocalNetworkUsageDescription"])
if kind == "check":
    path = app / "Contents/Info.plist"
    path.write_bytes(path.read_bytes().replace(b"<string>com.genx.domo</string>", b"<string>com.genx.domo.check</string>"))
else:
    share = app / "Contents/PlugIns/DomoShare.appex/Contents/Info.plist"
    write("DomoShare/Info.plist", share, "com.genx.domo.Share", "DomoShare", "XPC!", CFBundleDisplayName="Domo")
    share.write_bytes(share.read_bytes().replace(b"$(PRODUCT_MODULE_NAME)", b"DomoShare"))
    write("DomoUpdate/Info.plist", app / "Contents/Helpers/DomoUpdate.app/Contents/Info.plist", "com.genx.domo.Update", "DomoUpdate", "APPL",
          like="com.genx.domo", CFBundleDisplayName="Domo", CFBundleIconFile="AppIcon")
print(f"Version {of['MARKETING_VERSION']} ({of['CURRENT_PROJECT_VERSION']})")
END

rm -rf "$out/tmp"
echo "$app"
