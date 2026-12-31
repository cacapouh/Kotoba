#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash model.sh
if [[ ! -f .build/HaasCoreML.o || -n $(find Vendor/HaasCoreML -name '*.swift' -newer .build/HaasCoreML.o) ]]; then bash engine.sh; fi
if [[ ! -f .build/Kotoba.icns || Icon.swift -nt .build/Kotoba.icns ]]; then
  swift Icon.swift
  iconutil -c icns .build/Kotoba.iconset -o .build/Kotoba.icns
fi
app=dist/Kotoba.app
res=$app/Contents/Resources
mkdir -p "$res" "$app/Contents/MacOS"
cp LICENSE "$res/Kotoba-LICENSE.txt"
cp Info.plist "$app/Contents/"
cp .build/Kotoba.icns Vendor/LICENSE NOTICE.txt Examples/engineering.csv "$res/"
cp Vendor/HaasCoreML/PrivacyInfo.xcprivacy "$res/"
/usr/libexec/PlistBuddy -c 'Add :NSPrivacyAccessedAPITypes:2 dict' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPIType string NSPrivacyAccessedAPICategoryUserDefaults' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPITypeReasons array' -c 'Add :NSPrivacyAccessedAPITypes:2:NSPrivacyAccessedAPITypeReasons:0 string CA92.1' "$res/PrivacyInfo.xcprivacy"
ditto .model "$res/Model"
flags=()
if [[ $(xcrun --show-sdk-version | cut -d. -f1) -ge 26 ]]; then
  flags=(-Xlinker -weak_framework -Xlinker FoundationModels)
elif [[ -f .sdk/FoundationModels.swiftmodule ]]; then
  flags=(-I .sdk -L .sdk -Xlinker -weak-lFoundationModels)
else
  echo 'macOS 26 SDK (Xcode 26+) required for Apple Intelligence'; exit 1
fi
swiftc -swift-version 5 -target arm64-apple-macos15.0 -I .build "${flags[@]}" -whole-module-optimization Sources/*.swift Vendor/LiveMicrophone.swift .build/HaasCoreML.o -o "$app/Contents/MacOS/Kotoba"
swiftc -swift-version 5 -target arm64-apple-macos15.0 MCP/main.swift Sources/Proposals.swift -o "$app/Contents/MacOS/kotoba-mcp"
codesign --force --sign - "$app/Contents/MacOS/kotoba-mcp"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
file "$app/Contents/MacOS/Kotoba"
