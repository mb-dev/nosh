#!/bin/bash
# Retakes docs/screenshots from the made-up restaurants in docs/demo, in a new
# simulator paired with scripts/demo-server.mjs. No real server or vault is used.
#
#   SIM=path/to/sim scripts/screenshots.sh path/to/Nosh.app
#
# Needs NOSH_CHECKOUT, a built Restauranteer. SIM drives a headless simulator:
# it needs the commands create, delete, udid, install, launch, terminate, open,
# shot NAME --full (prints the file), swipe, tap and tap-label, on a 402 by 874
# point iPhone.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$1"
BUNDLE="$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")"
SIM="${SIM:?Set SIM to a simulator helper; see the top of this file}"
export IOS_SIM_DEVICE="nosh screenshots"
WORK="$(mktemp -d)"
SERVER=""
finish() {
    [ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null || true
    "$SIM" delete || true
    rm -rf "$WORK"
}
trap finish EXIT

"${NOSH_NODE:-node}" scripts/demo-server.mjs "$WORK/server" &
SERVER=$!
for _ in {1..20}; do [ -s "$WORK/server/link.txt" ] && break; sleep 0.5; done

"$SIM" create
DEVICE="$("$SIM" udid)"
xcrun simctl keychain "$DEVICE" add-root-cert "$WORK/server/cert.pem"
xcrun simctl location "$DEVICE" set 37.7955,-122.3937          # the Ferry Building
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4 --dataNetwork wifi
"$SIM" install "$APP"
xcrun simctl privacy "$DEVICE" grant location "$BUNDLE"
"$SIM" open "$(cat "$WORK/server/link.txt")"
sleep 4
"$SIM" tap-label Open exact
sleep 6

mkdir -p docs/screenshots
shot() {
    sips --resampleWidth 603 -s format jpeg -s formatOptions 85 "$("$SIM" shot "$1" --full)" --out "docs/screenshots/$1.jpg" >/dev/null
}
"$SIM" terminate "$BUNDLE"                             # drops the "back to" link in the status bar
"$SIM" launch "$BUNDLE"
sleep 9;                                          shot nearby
"$SIM" tap 243 825; sleep 2;                      shot places
"$SIM" tap 363 84;  sleep 8;                      shot map
"$SIM" tap 363 84;  sleep 2
"$SIM" tap 180 350; sleep 5;                      shot place     # Lantern & Rye
"$SIM" swipe 200 700 200 200 1; sleep 3;          shot place-maps
