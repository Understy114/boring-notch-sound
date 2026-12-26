#!/bin/bash
# Checks whether macOS accepts a charge limit below 80%. Takes about a minute and puts the old limit back.
# Run with: sudo bash Tests/battery-check.sh
[ "$(id -u)" = 0 ] || { echo "Run this with sudo."; exit 1; }
export HOME=/var/root
prefs=/var/root/Library/Preferences/com.apple.smartcharging.topoffprotection

level() { pmset -g batt | grep -Eo '[0-9]+%' | head -1 | tr -d '%'; }
limit() {
    pmset -g battlimit | awk '/{/{r="";s="";t=""} /Terminated/{t=$3} /LimitReason/{r=$3} /LimitSoc/{s=$3} /}/{if (t ~ /0/ && r ~ /manual/) {gsub(";","",s); print s; exit}}'
}
milliamps() { ioreg -rn AppleSmartBattery | awk -F'= ' '/^ *"Amperage"/{v=$2; if (length(v) > 15) v="discharging"; print v; exit}'; }
apply() { notifyutil -p com.apple.smartcharging.defaultschanged; }

now=$(level)
if [ -z "$now" ] || [ "$now" -lt 30 ]; then echo "Charge the battery above 30% first."; exit 1; fi
if ! pmset -g batt | grep -q "AC Power"; then echo "Plug in the charger first."; exit 1; fi

old_value=$(defaults read "$prefs" mclLimitValue 2>/dev/null)
old_state=$(defaults read "$prefs" MCLFeatureState 2>/dev/null)
if [[ ! "$old_value" =~ ^[0-9]+$ || ! "$old_state" =~ ^[0-9]+$ ]]; then
    echo "RESULT: STOPPED. Couldn't read the current limit (value '$old_value', state '$old_state'), so nothing was changed."
    exit 1
fi

restore() {
    trap - EXIT INT TERM HUP
    defaults write "$prefs" mclLimitValue -int "$old_value"
    defaults write "$prefs" MCLFeatureState -int "$old_state"
    apply
    sleep 8
    echo "Put back: limit $old_value (macOS now reports ${before:-none} -> $(limit))"
}
before=$(limit)
trap restore EXIT
trap 'exit 1' INT TERM HUP

target=$((now < 80 ? now - 5 : 70))
echo "Battery $now%, macOS limit ${before:-none}, saved limit $old_value. Trying $target% for up to 45 seconds..."
defaults write "$prefs" mclLimitValue -int "$target"
defaults write "$prefs" MCLFeatureState -int 1
apply

result=FAIL
for _ in $(seq 9); do
    sleep 5
    seen=$(limit)
    echo "  macOS limit: ${seen:-none}, battery current: $(milliamps) mA"
    [ "$seen" = "$target" ] && result=PASS
done
echo "RESULT: $result (asked for $target%, macOS reports ${seen:-none})"
