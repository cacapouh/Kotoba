#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
swiftc -target arm64-apple-macos15.0 -swift-version 5 -O -whole-module-optimization -parse-as-library -module-name HaasCoreML -emit-module -emit-module-path .build/HaasCoreML.swiftmodule -emit-object Vendor/HaasCoreML/*.swift -o .build/HaasCoreML.o
