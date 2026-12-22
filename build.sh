#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
app=build/Wheelback.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/Wheelback.iconset
xcrun swift icon.swift
iconutil -c icns build/Wheelback.iconset -o "$app/Contents/Resources/Wheelback.icns"
blood check
blood test
blood build wheelback --release --emit staticlib --emit-header build/wheel.h -o build/libwheel.a
cp Info.plist "$app/Contents/"
xcrun clang -Wall -O2 -fobjc-arc -Ibuild Mac.m build/libwheel.a \
  -framework Cocoa -framework ApplicationServices -framework IOKit \
  -o "$app/Contents/MacOS/Wheelback"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/Wheelback" --test
