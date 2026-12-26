#!/bin/bash
# Installs the background battery helper. Run with sudo, or from the Battery tab's setup button.
#   install.sh           install or update, and quit AlDente so they don't fight over the limit
#   install.sh --remove  remove it and put back the charge limit from before it was installed
set -u
[ "$(id -u)" = 0 ] && [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ] || { echo "Run this with sudo from your own account."; exit 1; }
label=local.boringnotch.battery
tool=/Library/PrivilegedHelperTools/$label
plist=/Library/LaunchDaemons/$label.plist
folder="/Library/Application Support/BoringNotchBattery"
here=$(cd "$(dirname "$0")" && pwd)

launchctl bootout system/$label 2>/dev/null && sleep 2

if [ "${1:-}" = --remove ]; then
    [ -x "$tool" ] && "$tool" --restore
    rm -f "$tool" "$plist" /var/log/$label.log
    rm -f "$folder/state.json" "$folder/status.json" "$folder/settings/config.json"
    rmdir "$folder/settings" "$folder" 2>/dev/null
    echo "Removed. Your earlier charge limit is back."
    exit 0
fi

[ -f "$here/build/battery-helper" ] || { echo "RESULT: FAILED, the helper hasn't been built."; exit 1; }
if pgrep -x AlDente >/dev/null; then
    echo "Quitting AlDente..."
    launchctl asuser "$SUDO_UID" sudo -u "#$SUDO_UID" osascript -e 'tell application "AlDente" to quit' >/dev/null 2>&1
    for _ in $(seq 20); do pgrep -x AlDente >/dev/null || break; sleep 0.5; done
    if pgrep -x AlDente >/dev/null; then echo "RESULT: FAILED, AlDente is still open. Quit it and run this again."; exit 1; fi
fi

mkdir -p /Library/PrivilegedHelperTools "$folder/settings"
chown root:wheel "$folder" && chmod 755 "$folder"
chown "$SUDO_UID" "$folder/settings" && chmod 755 "$folder/settings"
install -o root -g wheel -m 755 "$here/build/battery-helper" "$tool" || { echo "RESULT: FAILED to copy the helper."; exit 1; }
xattr -c "$tool" # a downloaded copy would otherwise be blocked
cat > "$plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>$tool</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Background</string>
<key>StandardErrorPath</key><string>/var/log/$label.log</string>
</dict></plist>
P
chown root:wheel "$plist" && chmod 644 "$plist"
rm -f "$folder/status.json"
launchctl bootstrap system "$plist" || { echo "RESULT: FAILED to start the helper."; exit 1; }
sleep 12
if [ -f "$folder/status.json" ]; then
    echo "RESULT: INSTALLED. $(cat "$folder/status.json")"
else
    echo "RESULT: FAILED, the helper started but isn't reporting."; tail -5 /var/log/$label.log
fi
