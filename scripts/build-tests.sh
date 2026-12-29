#!/usr/bin/env bash
# Compiles the unit tests on Linux, into the copy of the app for checks.
#
#   scripts/build-tests.sh [arm64|x86_64]     after scripts/build.sh check, for the same
#
# scripts/run-tests.sh signs and runs them on a Mac.
set -euo pipefail
arch=${1:-arm64}
cd "$(dirname "$0")/.."
bundle=${DARWIN_SWIFT_SDK:-$HOME/.swiftpm/swift-sdks/darwin.artifactbundle}/Developer
platform=$bundle/Platforms/MacOSX.platform/Developer
sdk=${MACOS_SDK:-$(ls -d "$platform"/SDKs/MacOSX[0-9]*.*.sdk | sort -V | tail -1)}
sdk_version=$(basename "$sdk" .sdk); sdk_version=${sdk_version#MacOSX}
runtime=$(ls "$bundle"/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/*/lib/darwin/libclang_rt.osx.a | tail -1)
app=build/check-$arch/Domo.app/Contents
work=build/tests
[[ -d $app ]] || { echo "Run scripts/build.sh check $arch first." >&2; exit 1; }
rm -rf "$work"; mkdir -p "$work"

swift=(swiftc -target "$arch-apple-macosx15.0" -sdk "$sdk"
  -resource-dir "$bundle/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
  -plugin-path "${SWIFT_PLUGINS:-/usr/lib/swift/usr/lib/swift/host/plugins}"
  -F "$platform/Library/Frameworks" -I "$platform/usr/lib" -L "$platform/usr/lib"
  -Xfrontend -enable-cross-import-overlays -swift-version 5 -suppress-warnings -Onone -D DEBUG -j "$(nproc)"
  -enable-upcoming-feature DisableOutwardActorInference -enable-upcoming-feature GlobalActorIsolatedTypesUsability
  -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature InferSendableFromCaptures
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature MemberImportVisibility
  "-use-ld=${LLD_BIN:-$(command -v ld64.lld)}" -Xlinker -arch -Xlinker "$arch"
  -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$sdk_version" -Xlinker "$runtime")

mapfile -t sources < <(find Domo -name '*.swift' | sort)
echo "Domo, as a library"
"${swift[@]}" -parse-as-library -module-name Domo -default-isolation MainActor -enable-testing \
  -emit-library -emit-module -emit-module-path "$work/Domo.swiftmodule" \
  -Xlinker -install_name -Xlinker @rpath/libDomo.dylib -o "$app/Frameworks/libDomo.dylib" "${sources[@]}"

cat > "$work/main.swift" <<'END'
import Testing

@main enum Tests {
    static func main() async { await Testing.__swiftPMEntryPoint() as Never }
}
END
mv "$work/main.swift" "$work/Start.swift"
echo "The tests"
"${swift[@]}" -parse-as-library -module-name DomoTests -I "$work" -L "$app/Frameworks" -lDomo -framework Testing \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib \
  -o "$app/MacOS/DomoTests" "$work/Start.swift" DomoTests/*.swift
rm -rf "$work"
(cd build/check-$arch && rm -f Tests.zip && zip -qry Tests.zip Domo.app)
echo build/check-$arch/Tests.zip
