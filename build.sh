#!/bin/bash
# Builds the app with its battery helper inside.
#   ./build.sh            makes "dist/Boring Notch Sound.app"
#   ./build.sh --install  also quits the running copy, replaces the one in /Applications and opens it
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
name="Boring Notch Sound"
id=local.boringnotch.sound
derived=${DERIVED_DATA:-dist/build}
work=$(mktemp -d)
searched=()
cleanup() {
    rm -rf "$work"
    [ ${#searched[@]} -eq 0 ] || security list-keychains -d user -s "${searched[@]}"
}
trap cleanup EXIT
mkdir -p dist BatteryDaemon/build

xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.2 BatteryDaemon/main.swift Shared/BatteryPolicy.swift Shared/BatteryReader.swift -o BatteryDaemon/build/battery-helper
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release -derivedDataPath "$derived" \
    -destination 'platform=macOS,arch=arm64' ONLY_ACTIVE_ARCH=YES build > dist/build.log 2>&1 ||
    { grep "error:" dist/build.log | sort -u || tail -20 dist/build.log; echo "BUILD FAILED. The full log is dist/build.log"; exit 1; }

# macOS tags files in synced folders like Documents, and signing refuses those tags. So sign in a temporary folder.
app="$work/$name.app"
ditto --noextattr --norsrc "$derived/Build/Products/Release/$name.app" "$app"
helper="$app/Contents/Resources/BatteryHelper"
mkdir -p "$helper/build"
cp BatteryDaemon/install.sh "$helper/"
cp BatteryDaemon/build/battery-helper "$helper/build/"
strip -S "$helper/build/battery-helper" 2>/dev/null
codesign --force --sign - "$helper/build/battery-helper" 2>/dev/null
# Adding files breaks the seal, so sign the outside again and keep the app's own permissions.
# With a key from make-signing-key.sh, macOS sees every build as the same app and keeps its permissions.
identity=-
options=()
label="Boring Notch Sound signing"
keychain="$HOME/Library/Keychains/boring-notch-signing.keychain-db"
if [ -e "$keychain" ]; then
    security unlock-keychain -p "$(security find-generic-password -s "$label" -w)" "$keychain"
    identity=$(security find-certificate -c "$label" -Z "$keychain" | awk '/SHA-1/ {print $3}')
    options=(--keychain "$keychain" --timestamp=none)
    # codesign only finds keys in the search list, so add ours until this script ends.
    while IFS= read -r line; do searched+=("$line"); done < <(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')
    security list-keychains -d user -s "${searched[@]}" "$keychain"
fi
sign() { codesign --force --sign "$identity" ${options[@]+"${options[@]}"} --preserve-metadata=identifier,entitlements,flags "$1" 2> "$work/sign.log" || { cat "$work/sign.log"; exit 1; }; }
sign "$app/Contents/XPCServices/BoringNotchXPCHelper.xpc"
sign "$app"
codesign --verify --deep --strict "$app"
rm -rf "dist/$name.app"
ditto "$app" "dist/$name.app"
echo "Built dist/$name.app"
[ "$identity" != - ] || echo "Not signed with a key, so macOS will ask for permissions again. Run ./make-signing-key.sh once to avoid that."

[ "${1:-}" = --install ] || exit 0
target="/Applications/$name.app"
if [ -e "$target" ] && [ "$(defaults read "$target/Contents/Info" CFBundleIdentifier)" != "$id" ]; then
    echo "$target is a different app, so it was left alone."; exit 1
fi
if pgrep -x "$name" >/dev/null; then
    osascript -e "tell application id \"$id\" to quit" >/dev/null
    for _ in $(seq 20); do pgrep -x "$name" >/dev/null || break; sleep 0.5; done
    if pgrep -x "$name" >/dev/null; then echo "The app is still open. Quit it and try again."; exit 1; fi
fi
rm -rf "$target"
ditto "$app" "$target"
open "$target"
echo "Installed and opened $target"
