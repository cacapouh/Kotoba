#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
arch=${1:-arm64}
case "$arch" in
  arm64) dest=dist/Kotoba.app ;;
  x86_64) dest=dist/intel-experimental/Kotoba.app ;;
  *) echo "Usage: bash build.sh [arm64|x86_64]" >&2; exit 2 ;;
esac
out=".build/$arch"
bash model.sh
if [[ ! -f "$out/HaasCoreML.o" || ! -f "$out/HaasCoreML.swiftmodule" ||
      engine.sh -nt "$out/HaasCoreML.o" || -n $(find Vendor/HaasCoreML -name '*.swift' -newer "$out/HaasCoreML.o") ]]; then
  bash engine.sh "$arch"
fi
if [[ ! -f .build/Kotoba.icns || Icon.swift -nt .build/Kotoba.icns ]]; then
  swift Icon.swift
  iconutil -c icns .build/Kotoba.iconset -o .build/Kotoba.icns
fi
# Build a fresh bundle so files from older builds cannot leak into releases.
stage=$(mktemp -d "$out/stage.XXXXXXXX")
app="$stage/Kotoba.app"
res=$app/Contents/Resources
mkdir -p "$res" "$app/Contents/MacOS"
cp LICENSE "$res/Kotoba-LICENSE.txt"
cp Info.plist "$app/Contents/"
cp .build/Kotoba.icns Vendor/LICENSE NOTICE.txt Examples/engineering.csv "$res/"
cp Vendor/HaasCoreML/PrivacyInfo.xcprivacy "$res/"
/usr/libexec/PlistBuddy -c 'Add :NSPrivacyAccessedAPITypes:2 dict' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPIType string NSPrivacyAccessedAPICategoryUserDefaults' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPITypeReasons array' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPITypeReasons:0 string CA92.1' "$res/PrivacyInfo.xcprivacy"
while read -r size hash path; do
  mkdir -p "$res/Model/$(dirname "$path")"
  cp ".model/$path" "$res/Model/$path"
done < Model.list
flags=()
if [[ "$arch" = x86_64 ]]; then
  flags=(-D INTEL_EXPERIMENTAL)
elif [[ $(xcrun --show-sdk-version | cut -d. -f1) -ge 26 ]]; then
  flags=(-Xlinker -weak_framework -Xlinker FoundationModels)
elif [[ -f .sdk/FoundationModels.swiftmodule ]]; then
  flags=(-I .sdk -L .sdk -Xlinker -weak-lFoundationModels)
else
  echo 'macOS 26 SDK (Xcode 26+) required for Apple Intelligence'; exit 1
fi
swiftc -swift-version 5 -target "$arch-apple-macos15.0" -I "$out" "${flags[@]}" -whole-module-optimization Sources/*.swift Vendor/LiveMicrophone.swift "$out/HaasCoreML.o" -o "$app/Contents/MacOS/Kotoba"
swiftc -swift-version 5 -target "$arch-apple-macos15.0" MCP/main.swift Sources/Proposals.swift -o "$app/Contents/MacOS/kotoba-mcp"
codesign --force --sign - "$app/Contents/MacOS/kotoba-mcp"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
for exe in Kotoba kotoba-mcp; do
  test "$(lipo -archs "$app/Contents/MacOS/$exe")" = "$arch"
done
mkdir -p "$(dirname "$dest")"
if [[ -e "$dest" ]]; then mv "$dest" "$stage/previous.app"; fi
if ! mv "$app" "$dest"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest"; fi
  exit 1
fi
if [[ -d "$stage/previous.app" ]]; then
  echo "Previous bundle retained at $stage/previous.app"
else
  rmdir "$stage"
fi
file "$dest/Contents/MacOS/Kotoba"
