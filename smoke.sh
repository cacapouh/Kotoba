#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .smoke
target="$(uname -m)-apple-macos15.0"
swiftc -swift-version 5 -target "$target" -whole-module-optimization -parse-as-library -module-name HaasCoreML -emit-module -emit-module-path .smoke/HaasCoreML.swiftmodule -emit-object Vendor/HaasCoreML/*.swift -o .smoke/HaasCoreML.o
sources=()
for path in Sources/*.swift; do
  if [[ "$path" != Sources/App.swift ]]; then sources+=("$path"); fi
done
sed 's/@main struct Kotoba/struct Kotoba/' Sources/App.swift > .smoke/App.swift
swiftc -swift-version 5 -target "$target" -I .smoke -whole-module-optimization .smoke/App.swift "${sources[@]}" Tests/Smoke.swift Vendor/LiveMicrophone.swift .smoke/HaasCoreML.o -o .smoke/check
.smoke/check
