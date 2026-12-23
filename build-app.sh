#!/bin/zsh
# Build Suara.app from the Swift package and zip it for distribution.
set -e
cd "$(dirname "$0")"

swift build -c release

APP=build/Suara.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Suara "$APP/Contents/MacOS/Suara"
cp Info.plist "$APP/Contents/Info.plist"

# ad-hoc signature: enough to run locally / via right-click Open on other Macs
codesign --force --deep -s - "$APP"

ditto -c -k --keepParent "$APP" build/Suara-Mac.zip
echo "Built: $APP"
echo "Distributable: build/Suara-Mac.zip ($(du -h build/Suara-Mac.zip | cut -f1))"
