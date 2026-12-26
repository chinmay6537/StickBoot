#!/bin/bash
# Builds build/StickBoot.app with Apple's Command Line Tools. Needs Tools/ (see README).
set -eu
cd "$(dirname "$0")/.."
app="build/StickBoot.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/* "$app/Contents/Resources/"
mv "$app/Contents/Resources/Info.plist" "$app/Contents/"
cp Tools/* "$app/Contents/MacOS/"
swiftc -swift-version 5 -parse-as-library -O Sources/Engine/*.swift Sources/App/*.swift -o "$app/Contents/MacOS/StickBoot"
codesign --force -s - "$app/Contents/MacOS/"* 2>/dev/null
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
du -sh "$app"
