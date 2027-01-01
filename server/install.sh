#!/bin/sh
# Runs the Restauranteer sync server as a login service on this Mac and offers
# only its sync API, and the page behind the pairing link, to the tailnet over
# HTTPS.
#
#   server/install.sh             install or restart (also after an update)
#   server/install.sh uninstall   remove the service and its Tailscale address
#
# Needs a built checkout of https://github.com/adamXbot/restauranteer. The
# token is created once in $CONFIG and never printed.
set -eu

LABEL="com.moshechen.nosh-server"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CHECKOUT="${NOSH_CHECKOUT:-$HOME/workspace/restauranteer}"
VAULT="${NOSH_VAULT:-$HOME/workspace/nosh-vault}"
CONFIG="$HOME/.config/nosh/server.env"
STATE="$HOME/Library/Application Support/nosh-server"
LOG="$HOME/Library/Logs/nosh-server.log"
# The address phones use is $HTTPS_PORT on the tailnet. The server itself listens
# on $PORT, on this Mac only; the two differ so the outside number stays free
# here for other programs.
HTTPS_PORT=8798
PORT="${NOSH_PORT:-18788}"

PAIR_LABEL="com.moshechen.nosh-pair"
PAIR_PLIST="$HOME/Library/LaunchAgents/$PAIR_LABEL.plist"
PAIR_SCRIPT="$(cd "$(dirname "$0")" && pwd)/pair.mjs"
PAIR_PORT=18798

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/$PAIR_LABEL" 2>/dev/null || true

if [ "${1:-}" = "uninstall" ]; then
    rm -f "$PLIST" "$PAIR_PLIST"
    tailscale serve --https="$HTTPS_PORT" --set-path=/api/sync off 2>/dev/null || true
    tailscale serve --https="$HTTPS_PORT" --set-path=/pair off 2>/dev/null || true
    echo "Removed $LABEL. The restaurants in $VAULT and the token were left in place."
    exit 0
fi

# better-sqlite3 is compiled for one Node version, so the service uses the
# version the checkout was built with rather than whatever is on PATH.
NODE="${NOSH_NODE:-$(mise where node@24 2>/dev/null || true)/bin/node}"
[ -x "$NODE" ] || NODE="$(command -v node || true)"
[ -x "$NODE" ] || { echo "Node not found; set NOSH_NODE" >&2; exit 1; }
[ -f "$CHECKOUT/build/index.js" ] || { echo "No build in $CHECKOUT" >&2; exit 1; }

mkdir -p "$VAULT/Restaurants" "$STATE" "$(dirname "$CONFIG")" "$HOME/Library/LaunchAgents"
chmod 700 "$(dirname "$CONFIG")"
[ -f "$CONFIG" ] || (umask 077; echo "RESTAURANTEER_SYNC_TOKEN=$(openssl rand -hex 32)" > "$CONFIG")

cat > "$PLIST" <<PLIST_END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$NODE</string>
    <string>--env-file=$CONFIG</string>
    <string>$CHECKOUT/build/index.js</string>
  </array>
  <key>WorkingDirectory</key><string>$CHECKOUT</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>NODE_ENV</key><string>production</string>
    <key>HOST</key><string>127.0.0.1</string>
    <key>PORT</key><string>$PORT</string>
    <key>VAULT_PATH</key><string>$VAULT</string>
    <key>RESTAURANTEER_STATE_DIR</key><string>$STATE</string>
    <key>BODY_SIZE_LIMIT</key><string>64M</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST_END

cat > "$PAIR_PLIST" <<PLIST_END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$PAIR_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$NODE</string>
    <string>--env-file=$CONFIG</string>
    <string>$PAIR_SCRIPT</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PORT</key><string>$PAIR_PORT</string>
    <key>PAIR_CODE_FILE</key><string>$(dirname "$CONFIG")/pair-code</string>
    <key>NOSH_CHECKOUT</key><string>$CHECKOUT</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST_END

launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl bootstrap "gui/$(id -u)" "$PAIR_PLIST"

# Tailscale remembers this (--bg) across restarts. Only the token-protected
# path and the pairing page are offered; Restauranteer's own web pages, which
# have no login, stay on this Mac.
tailscale serve --bg --https="$HTTPS_PORT" --set-path=/api/sync "http://127.0.0.1:$PORT/api/sync" >/dev/null
tailscale serve --bg --https="$HTTPS_PORT" --set-path=/pair "http://127.0.0.1:$PAIR_PORT/pair" >/dev/null

for _ in 1 2 3 4 5 6 7 8 9 10; do
    if curl -fsS -m 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
        echo "Running: $LABEL on 127.0.0.1:$PORT, restaurants in $VAULT, output in $LOG"
        echo "server/pair-link.sh prints the link that connects the iPhone."
        exit 0
    fi
    sleep 1
done
echo "The server did not answer on port $PORT; see $LOG" >&2
exit 1
