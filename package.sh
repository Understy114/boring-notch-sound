#!/bin/bash
# Builds the app with its battery helper inside and makes a .dmg to share, with the source code included.
set -euo pipefail
cd "$(dirname "$0")"
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so the included source matches the app."; exit 1; }
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
name="Boring Notch Sound"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p dist BatteryDaemon/build

xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.2 BatteryDaemon/main.swift Shared/BatteryPolicy.swift Shared/BatteryReader.swift -o BatteryDaemon/build/battery-helper
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release -derivedDataPath "${DERIVED_DATA:-dist/build}" \
    -destination 'platform=macOS,arch=arm64' ONLY_ACTIVE_ARCH=YES build > dist/build.log 2>&1 || { grep "error:" dist/build.log; exit 1; }

app="$work/disk/$name.app"
mkdir -p "$work/disk"
ditto "${DERIVED_DATA:-dist/build}/Build/Products/Release/$name.app" "$app"
helper="$app/Contents/Resources/BatteryHelper"
mkdir -p "$helper/build"
cp BatteryDaemon/install.sh "$helper/"
cp BatteryDaemon/build/battery-helper "$helper/build/"
strip -S "$helper/build/battery-helper" 2>/dev/null
codesign --force --sign - "$helper/build/battery-helper"
# Adding files breaks the seal, so sign the outside again and keep the app's own permissions.
codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$app"
codesign --verify --deep --strict "$app"

version=$(defaults read "$app/Contents/Info" CFBundleShortVersionString)
ln -s /Applications "$work/disk/Applications"
git archive --format=zip --prefix="boring-notch-sound-$version/" -o "$work/disk/Source code.zip" HEAD
cat > "$work/disk/Read me first.txt" <<T
BORING NOTCH SOUND $version

1. Drag the app onto the Applications folder.
2. Open it from Applications. macOS will block it the first time, because it isn't signed with a paid Apple account.
3. Open System Settings > Privacy & Security, scroll down and click "Open Anyway".
4. Hover over the notch.

Charge control: open the Battery tab and click "Set up battery control". It asks for your password once and needs macOS 26.
If you use AlDente, setup will quit it. Remove it, or the two will fight over your charge limit.

Clipboard: click "Allow one-click paste" in the Clipboard tab if you want clicks to paste for you.

Needs a Mac with Apple silicon and macOS 14.2 or later.
To uninstall, see README.md in "Source code.zip".

Based on Boring Notch by TheBoredTeam (github.com/TheBoredTeam/boring.notch). Free software under the GPL-3.0 license.
T
rm -f "dist/$name $version.dmg"
hdiutil create -quiet -volname "$name" -srcfolder "$work/disk" -format UDZO "dist/$name $version.dmg"
echo "dist/$name $version.dmg"
