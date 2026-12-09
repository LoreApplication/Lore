#!/bin/bash
# usage: shot.sh SIM SCREEN OUT [waitSeconds]
# Relaunches the app in demo mode on SCREEN, waits, then takes a screenshot.
SIM=$1; SCREEN=$2; OUT=$3; WAIT=${4:-25}
BID=com.noahbutler.LoreApp
xcrun simctl terminate "$SIM" "$BID" >/dev/null 2>&1
sleep 1
xcrun simctl launch "$SIM" "$BID" -LoreDemoMode -LoreDemoScreen "$SCREEN" >/dev/null
sleep "$WAIT"
xcrun simctl io "$SIM" screenshot --type=png "$OUT" >/dev/null 2>&1
echo "$OUT $(sips -g pixelWidth -g pixelHeight "$OUT" | tail -2 | awk '{print $2}' | tr '\n' 'x')"
