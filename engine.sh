#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
arch=${1:-arm64}
case "$arch" in
  arm64|x86_64) ;;
  *) echo "Expected arm64 or x86_64" >&2; exit 2 ;;
esac
out=".build/$arch"
mkdir -p "$out"
swiftc -target "$arch-apple-macos15.0" -swift-version 5 -O -whole-module-optimization \
  -parse-as-library -module-name HaasCoreML -emit-module -emit-module-path "$out/HaasCoreML.swiftmodule" \
  -emit-object Vendor/HaasCoreML/*.swift -o "$out/HaasCoreML.o"
