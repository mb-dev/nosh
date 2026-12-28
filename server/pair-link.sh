#!/bin/sh
# Prints the link that connects an iPhone to this Mac. Opened on a computer,
# it shows the same link as a code for the iPhone's camera.
#
#   server/pair-link.sh         the current link
#   server/pair-link.sh --new   replace it; the old link stops working, phones
#                               that are already connected stay connected
set -eu
FILE="$HOME/.config/nosh/pair-code"
if [ "${1:-}" = "--new" ] || [ ! -s "$FILE" ]; then
    (umask 077; openssl rand -hex 12 > "$FILE.new" && mv "$FILE.new" "$FILE")
fi
HOST="$(tailscale status --json 2>/dev/null | plutil -extract Self.DNSName raw -o - -)"
echo "https://${HOST%.}:8798/pair/$(cat "$FILE")"
