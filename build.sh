#!/bin/bash
# Сборка Music Widget без Xcode (нужны только Command Line Tools: xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Music Widget.app"
VERSION="${VERSION:-1.0.0}"

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" main.swift -o "build/MusicWidget-$arch"
done
lipo -create build/MusicWidget-arm64 build/MusicWidget-x86_64 -output "$APP/Contents/MacOS/MusicWidget"
rm build/MusicWidget-arm64 build/MusicWidget-x86_64

codesign --force --deep -s - "$APP"
(cd build && ditto -c -k --keepParent "Music Widget.app" "MusicWidget-$VERSION.zip")

echo "Готово: $APP"
echo "Архив для GitHub Releases: build/MusicWidget-$VERSION.zip"
[[ "${1:-}" == "--install" ]] && { rm -rf "/Applications/Music Widget.app"; cp -R "$APP" /Applications/; echo "Установлено в /Applications"; }
