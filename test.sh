#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash model.sh
say -v Kyoko -o .test.aiff "こんにちは。これは日本語の音声入力のテストです。"
afconvert -f WAVE -d LEI16@16000 .test.aiff .test.wav
swiftc -O -whole-module-optimization -target "$(uname -m)-apple-macos15.0" Vendor/HaasCoreML/*.swift Tests/Recognize.swift -o .recognize
./.recognize
