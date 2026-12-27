#!/bin/bash
# Builds the app with its battery helper inside and makes a .dmg to share, with the source code included.
set -euo pipefail
cd "$(dirname "$0")"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "This needs a git copy of the project. To build the app for yourself, use ./build.sh"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so the included source matches the app."; exit 1; }
name="Om's MacBook Notch"
file="Oms-MacBook-Notch" # for downloads, where an apostrophe causes trouble
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

./build.sh
app="$work/disk/$name.app"
mkdir -p "$work/disk"
ditto --noextattr --norsrc "dist/$name.app" "$app"
codesign --verify --deep --strict "$app"

version=$(defaults read "$app/Contents/Info" CFBundleShortVersionString)
ln -s /Applications "$work/disk/Applications"
git archive --format=zip --prefix="oms-macbook-notch-$version/" -o "$work/disk/Source code.zip" HEAD
cat > "$work/disk/Read me first.txt" <<T
$name $version

1. Drag the app onto the Applications folder.
2. Open it from Applications. macOS will block it the first time, because it isn't signed with a paid Apple account.
3. Open System Settings > Privacy & Security, scroll down and click "Open Anyway".
4. Hover over the notch.

If you have an older copy called Boring Notch Sound, quit it and move it to the Trash first. Your settings carry over.

Charge control: open the Battery tab and click "Set up battery control". It asks for your password once and needs macOS 26.
If you use AlDente, setup will quit it. Remove it, or the two will fight over your charge limit.

Clipboard: click "Allow one-click paste" in the Clipboard tab if you want clicks to paste for you.

Needs a Mac with Apple silicon and macOS 14.2 or later.
To change the app yourself or with an AI agent, unzip "Source code.zip" and start with AGENTS.md.
To uninstall, see README.md in "Source code.zip".

Based on Boring Notch by TheBoredTeam (github.com/TheBoredTeam/boring.notch). Free software under the GPL-3.0 license.
T
rm -f "dist/$file-$version.dmg"
hdiutil create -quiet -volname "$name" -srcfolder "$work/disk" -format UDZO "dist/$file-$version.dmg"
echo "dist/$file-$version.dmg"

# The same contents as a zip, for sending straight to someone.
folder="$work/$name $version"
zip="$PWD/dist/$file-$version.zip"
mv "$work/disk" "$folder"
rm "$folder/Applications"
rm -f "$zip"
ditto -c -k --norsrc --keepParent "$folder" "$zip"
echo "$zip"
